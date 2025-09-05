// SPDX-License-Identifier: MIT
pragma solidity ^0.8.13;

import {CredibleTest} from "credible-std/CredibleTest.sol";
import {Test} from "forge-std/Test.sol";

import {OracleDualPriceAssertions} from "../src/OracleDualPriceAssertions.a.sol";

import {IAddressesProvider} from "../../contracts/interfaces/IAddressesProvider.sol";
import {IPriceFeed} from "../../contracts/interfaces/IPriceFeed.sol";
import {IIndexPriceFeed} from "../../contracts/interfaces/IIndexPriceFeed.sol";

// Minimal struct stub to satisfy function signature without importing full FeeCollector
library IFeeCollector_Stub {
    struct TradingFeeTier {
        int256 makerFee;
        uint256 takerFee;
    }
}

/// Tests for OracleDualPriceAssertions
///
/// Design:
/// - Minimal mocks for primary/index price feeds that expose only the required surface.
/// - A tiny addresses provider wires both oracles to the adopter.
/// - A PositionManager-shaped adopter emits the same selectors and performs the oracle reads.
/// - Each test registers exactly one assertion function and makes one tx immediately after.
///   This isolation ensures the trigger binds to the intended call.
contract TestOracleDualPriceAssertions is CredibleTest, Test {
    MockPrimaryOracle primary;
    MockIndexOracle index;
    MockAddressesProvider ap;
    MockPositionManagerAdopter adopter;

    address token = address(0xA11CE);

    function setUp() public {
        primary = new MockPrimaryOracle();
        index = new MockIndexOracle();
        ap = new MockAddressesProvider(address(primary), address(index));
        adopter = new MockPositionManagerAdopter(ap);

        primary.setPrice(token, 1_000e30);
        index.setPriceDirect(token, 1_000e30);
    }

    function _createData() internal pure returns (bytes memory) {
        return abi.encodePacked(type(OracleDualPriceAssertions).creationCode);
    }

    // Prices do not change within the tx → assertion passes
    function testOracleDualPrice_ConstantPasses() public {
        cl.assertion({
            adopter: address(adopter),
            createData: _createData(),
            fnSelector: OracleDualPriceAssertions.assertionOraclePricesInvariant.selector
        });

        // orderId=0 → no mutation; account param doubles as token id
        adopter.increasePosition(
            0, 0, token, address(0), 0, false, 0, IFeeCollector_Stub.TradingFeeTier(0, 0), 0, 0, address(0), 0
        );
    }

    // Index oracle changes intratx via a non-skip function → assertion reverts
    function testOracleDualPrice_ChangeWithoutSkipReverts() public {
        cl.assertion({
            adopter: address(adopter),
            createData: _createData(),
            fnSelector: OracleDualPriceAssertions.assertionOraclePricesInvariant.selector
        });

        vm.expectRevert(bytes("ORC2: index oracle changed intratx"));
        adopter.increasePosition(
            0, 1, token, address(0), 0, false, 0, IFeeCollector_Stub.TradingFeeTier(0, 0), 0, 0, address(0), 0
        );
    }

    // Index oracle updated via known update selector → assertion skips
    function testOracleDualPrice_UpdateSelectorSkips() public {
        cl.assertion({
            adopter: address(adopter),
            createData: _createData(),
            fnSelector: OracleDualPriceAssertions.assertionOraclePricesInvariant.selector
        });

        adopter.increasePosition(
            0, 2, token, address(0), 0, false, 0, IFeeCollector_Stub.TradingFeeTier(0, 0), 0, 0, address(0), 0
        );

        // Verify update actually happened
        assertEq(index.getPrice(token), 1_000e30 + 1, "index oracle price not updated");
    }
}

// --- Mocks moved below tests for visibility ---

// Minimal mock: primary oracle
contract MockPrimaryOracle is IPriceFeed {
    mapping(address => uint256) public price;

    function setPrice(address token, uint256 p) external {
        price[token] = p;
    }

    function getPrice(address token) external view override returns (uint256) {
        return price[token];
    }

    function getPriceSafely(address token) external view override returns (uint256) {
        return price[token];
    }

    function decimals() external pure override returns (uint256) {
        return 30;
    }
}

// Minimal mock: index oracle
contract MockIndexOracle is IIndexPriceFeed {
    mapping(address => uint256) public price;

    // Matches the selector checked for skip
    function updatePrice(address[] calldata tokens, uint256[] memory prices) external override {
        require(tokens.length == prices.length, "len");
        for (uint256 i = 0; i < tokens.length; i++) {
            price[tokens[i]] = prices[i];
        }
    }

    // Helper used to change price without matching the skip selector
    function setPriceDirect(address token, uint256 p) external {
        price[token] = p;
    }

    function getPrice(address token) external view override returns (uint256) {
        return price[token];
    }

    function getPriceSafely(address token) external view override returns (uint256) {
        return price[token];
    }

    function decimals() external pure override returns (uint256) {
        return 30;
    }
}

// Minimal mock: addresses provider
contract MockAddressesProvider is IAddressesProvider {
    address public override priceOracle;
    address public override indexPriceOracle;

    constructor(address _primary, address _index) {
        priceOracle = _primary;
        indexPriceOracle = _index;
    }

    // Unused in this test but required by interface
    function backtracker() external pure returns (address) {
        return address(0);
    }

    function roleManager() external pure returns (address) {
        return address(0);
    }

    function pool() external pure returns (address) {
        return address(0);
    }

    function poolView() external pure returns (address) {
        return address(0);
    }

    function fundingRate() external pure returns (address) {
        return address(0);
    }

    function executionLogic() external pure returns (address) {
        return address(0);
    }

    function liquidationLogic() external pure returns (address) {
        return address(0);
    }

    function orderManager() external pure returns (address) {
        return address(0);
    }

    function feeCollector() external pure returns (address) {
        return address(0);
    }

    function riskReserve() external pure returns (address) {
        return address(0);
    }

    function WETH() external pure returns (address) {
        return address(0);
    }

    function timelock() external pure returns (address) {
        return address(0);
    }
}

// Minimal adopter with PositionManager-like surface for selectors the assertion registers
contract MockPositionManagerAdopter {
    IAddressesProvider public ADDRESS_PROVIDER;

    constructor(IAddressesProvider ap) {
        ADDRESS_PROVIDER = ap;
    }

    // Use the signature from PositionManager so the selector matches exactly
    function increasePosition(
        uint256, /*pairIndex*/
        uint256 orderId,
        address account,
        address, /*keeper*/
        uint256, /*sizeAmount*/
        bool, /*isLong*/
        int256, /*collateral*/
        IFeeCollector_Stub.TradingFeeTier memory, /*tier*/
        uint256, /*referralsRatio*/
        uint256, /*referralUserRatio*/
        address, /*referralOwner*/
        uint256 /*oraclePrice*/
    ) external {
        address token = account; // repurpose as token id for simplicity
        address p = ADDRESS_PROVIDER.priceOracle();
        address q = ADDRESS_PROVIDER.indexPriceOracle();

        if (orderId == 1) {
            // mutate index oracle price without using the skip signature
            MockIndexOracle(q).setPriceDirect(token, MockIndexOracle(q).price(token) + 1);
        } else if (orderId == 2) {
            // mutate via the update signature (assertion will skip)
            address[] memory tokens = new address[](1);
            tokens[0] = token;
            uint256[] memory prices = new uint256[](1);
            prices[0] = MockIndexOracle(q).price(token) + 1;
            IIndexPriceFeed(q).updatePrice(tokens, prices);
        }

        // Reads that the assertion traces to collect tokens
        IPriceFeed(p).getPriceSafely(token);
        IIndexPriceFeed(q).getPrice(token);
    }

    // Keep the signature for completeness (unused here)
    function decreasePosition(
        uint256,
        uint256,
        address account,
        address,
        uint256,
        bool,
        int256,
        IFeeCollector_Stub.TradingFeeTier memory,
        uint256,
        uint256,
        address,
        uint256
    ) external {
        address token = account;
        address p = ADDRESS_PROVIDER.priceOracle();
        address q = ADDRESS_PROVIDER.indexPriceOracle();
        IPriceFeed(p).getPriceSafely(token);
        IIndexPriceFeed(q).getPrice(token);
    }
}
