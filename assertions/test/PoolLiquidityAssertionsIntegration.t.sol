// SPDX-License-Identifier: MIT
pragma solidity ^0.8.13;

import {CredibleTest} from "credible-std/CredibleTest.sol";
import {Test} from "forge-std/Test.sol";

import {PoolLiquidityAssertions} from "../src/PoolLiquidityAssertions.a.sol";

import {AddressesProvider} from "../../contracts/AddressesProvider.sol";
import {RoleManager} from "../../contracts/RoleManager.sol";
import {Pool} from "../../contracts/pool/Pool.sol";
import {PoolView} from "../../contracts/pool/PoolView.sol";
import {PoolTokenFactory} from "../../contracts/pool/PoolTokenFactory.sol";

import {IPool} from "../../contracts/interfaces/IPool.sol";
import {IOraclePriceFeed} from "../../contracts/interfaces/IOraclePriceFeed.sol";
import {IIndexPriceFeed} from "../../contracts/interfaces/IIndexPriceFeed.sol";
import {ILiquidityCallback} from "../../contracts/interfaces/ILiquidityCallback.sol";
import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";

import {MockERC20Token} from "../../contracts/mock/MockERC20Token.sol";

// Integration-style tests using real Pool/PoolView/AddressesProvider and ERC20s
// Invariant focus: LP ownership on withdrawal and add-liquidity accounting
contract TestPoolLiquidityAssertionsIntegration is CredibleTest, Test, ILiquidityCallback {
    AddressesProvider ap;
    RoleManager roleManager;
    Pool pool;
    PoolView poolView;
    PoolTokenFactory factory;
    FixedPriceOracle oracle;

    MockERC20Token indexToken;
    MockERC20Token stableToken;

    address user = address(0xA11CE);

    function setUp() public {
        // Deploy core registry and role manager
        ap = new AddressesProvider(address(0xBEEF), address(this));
        roleManager = new RoleManager();
        ap.setRolManager(address(roleManager));

        // Grant pool admin to this test (router/admin)
        roleManager.addPoolAdmin(address(this));

        // Deploy oracle and wire it up
        oracle = new FixedPriceOracle(1_000e30);
        ap.initialize(address(oracle), address(oracle), address(0), address(0), address(0), address(0));

        // Deploy factory, pool, and poolView
        factory = new PoolTokenFactory(ap);
        pool = new Pool();
        pool.initialize(ap, factory);
        poolView = new PoolView();
        poolView.initialize(ap);
        pool.setPoolView(address(poolView));
        poolView.setPool(address(pool));

        // Make this test the router
        pool.setRouter(address(this));

        // Install a dummy position manager so lpFairPrice->lpProfit works
        DummyPositionManager dpm = new DummyPositionManager();
        pool.setPositionManager(address(dpm));

        // Deploy tokens and configure pool
        indexToken = new MockERC20Token("INDEX", "IDX", 18);
        stableToken = new MockERC20Token("STABLE", "USD", 18);
        pool.addStableToken(address(stableToken));
        pool.addPair(address(indexToken), address(stableToken));

        // Enable the pair (defaults to disabled after addPair)
        IPool.Pair memory pr = pool.getPair(1);
        pr.enable = true;
        pool.updatePair(1, pr);

        // Seed user balances and approvals for addLiquidity callback
        indexToken.mint(user, 1_000_000 ether);
        stableToken.mint(user, 1_000_000 ether);
        vm.startPrank(user);
        indexToken.approve(address(this), type(uint256).max);
        stableToken.approve(address(this), type(uint256).max);
        // Pre-approve LP to router even before minting (allowed by ERC20)
        IERC20(_pairToken()).approve(address(this), 0);
        IERC20(_pairToken()).approve(address(this), type(uint256).max);
        vm.stopPrank();

        // Also approve LP for the non-owner test addresses to surface balance errors instead of allowance errors
        address notOwner1 = address(0xB0B);
        address notOwner2 = address(0xC0FFEE);
        vm.startPrank(notOwner1);
        IERC20(_pairToken()).approve(address(this), 0);
        IERC20(_pairToken()).approve(address(this), type(uint256).max);
        vm.stopPrank();
        vm.startPrank(notOwner2);
        IERC20(_pairToken()).approve(address(this), 0);
        IERC20(_pairToken()).approve(address(this), type(uint256).max);
        vm.stopPrank();
    }

    // ILiquidityCallback for add/remove liquidity flows
    function addLiquidityCallback(
        address indexTokenAddr,
        address stableTokenAddr,
        uint256 indexAmount,
        uint256 stableAmount,
        bytes calldata data
    ) external override {
        address sender = abi.decode(data, (address));
        if (indexAmount > 0) IERC20(indexTokenAddr).transferFrom(sender, msg.sender, indexAmount);
        if (stableAmount > 0) IERC20(stableTokenAddr).transferFrom(sender, msg.sender, stableAmount);
    }

    function removeLiquidityCallback(address pairToken, uint256 amount, bytes calldata data) external override {
        address sender = abi.decode(data, (address));
        IERC20(pairToken).transferFrom(sender, msg.sender, amount);
    }

    function _pairToken() internal view returns (address) {
        IPool.Pair memory pair = pool.getPair(1);
        return pair.pairToken;
    }

    function _mintLpToUser(uint256 indexAmt, uint256 stableAmt) internal {
        // Snapshot balances before
        uint256 userIndexBefore = indexToken.balanceOf(user);
        uint256 userStableBefore = stableToken.balanceOf(user);
        uint256 poolIndexBefore = indexToken.balanceOf(address(pool));
        uint256 poolStableBefore = stableToken.balanceOf(address(pool));
        uint256 userLpBefore = IERC20(_pairToken()).balanceOf(user);

        // User adds liquidity via router (this). Data encodes user for callbacks
        vm.prank(address(this));
        (uint256 mintAmount,,) = pool.addLiquidity(user, 1, indexAmt, stableAmt, abi.encode(user));

        // Assert balances updated as expected
        assertEq(indexToken.balanceOf(user), userIndexBefore - indexAmt, "user index decreased by indexAmt");
        assertEq(stableToken.balanceOf(user), userStableBefore - stableAmt, "user stable decreased by stableAmt");
        assertEq(indexToken.balanceOf(address(pool)), poolIndexBefore + indexAmt, "pool index increased by indexAmt");
        assertEq(
            stableToken.balanceOf(address(pool)), poolStableBefore + stableAmt, "pool stable increased by stableAmt"
        );
        assertEq(IERC20(_pairToken()).balanceOf(user), userLpBefore + mintAmount, "user LP increased by mintAmount");

        // Sanity: allowance set (setup stage pre-approved)
        assertGe(IERC20(_pairToken()).allowance(user, address(this)), mintAmount, "LP allowance not set by user");
    }

    function _createData() internal pure returns (bytes memory) {
        return type(PoolLiquidityAssertions).creationCode;
    }

    // Positive: LP ownership invariant holds for valid owner
    function testLpOwnershipRealPool_Passes() public {
        _mintLpToUser(1_000 ether, 0);

        cl.assertion({
            adopter: address(pool),
            createData: _createData(),
            fnSelector: PoolLiquidityAssertions.assertionLpOwnershipOnWithdrawal.selector
        });

        vm.prank(address(this));

        pool.removeLiquidity(payable(user), 1, 100 ether, false, abi.encode(user));
    }

    // Negative: Using a different address than the LP owner should revert due to lack of LP balance
    // TODO: Currently fails because the user doesn't have the needed LP balance.
    // We need to use a mock to simulate the a non-owner being able to withdraw without LP balance,
    // so that the assertion can catch it, instead of the erc20 call reverting
    function testLpOwnershipRealPool_RevertsForNonOwner() public {
        _mintLpToUser(1_000 ether, 0);
        address notOwner = address(0xB0B);

        cl.assertion({
            adopter: address(pool),
            createData: _createData(),
            fnSelector: PoolLiquidityAssertions.assertionLpOwnershipOnWithdrawal.selector
        });

        vm.expectRevert("LP1: Insufficient LP token balance");
        vm.prank(address(this));
        pool.removeLiquidity(payable(user), 1, 100 ether, false, abi.encode(notOwner));
    }

    // Positive: Add-liquidity accounting invariant on real pool
    function testAddLiquidityAccountingRealPool_Passes() public {
        cl.assertion({
            adopter: address(pool),
            createData: _createData(),
            fnSelector: PoolLiquidityAssertions.assertionAddLiquidityAccounting.selector
        });

        vm.prank(address(this));
        (uint256 mintAmount,,) = pool.addLiquidity(user, 1, 500 ether, 500 ether, abi.encode(user));
    }
}

// Simple oracle that returns a constant price for all tokens
contract FixedPriceOracle is IOraclePriceFeed {
    uint256 public immutable price;

    constructor(uint256 _price) {
        price = _price;
    }

    function getPrice(address) external view override returns (uint256) {
        return price;
    }

    function getPriceSafely(address) external view override returns (uint256) {
        return price;
    }

    function updateHistoricalPrice(address[] calldata, bytes[] calldata, uint64) external payable override {}
    function removeHistoricalPrice(uint64, address[] calldata) external override {}

    function getHistoricalPrice(uint64, address) external view override returns (uint256) {
        return price;
    }

    function decimals() external pure override returns (uint256) {
        return 30;
    }
}

// Minimal position manager stub used by Pool.lpProfit via PoolView.lpFairPrice
contract DummyPositionManager {
    function getExposedPositions(uint256) external pure returns (int256) {
        return 0;
    }
}
