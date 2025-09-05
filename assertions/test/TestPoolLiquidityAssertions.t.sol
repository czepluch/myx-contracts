// SPDX-License-Identifier: MIT
pragma solidity ^0.8.13;

import {CredibleTest} from "credible-std/CredibleTest.sol";
import {Test} from "forge-std/Test.sol";
import {PoolLiquidityAssertions} from "../src/PoolLiquidityAssertions.a.sol";
import {IPool} from "../../contracts/interfaces/IPool.sol";

/**
 * @title Test Pool Liquidity Assertions
 * @dev Tests invariants for pool liquidity:
 *  - LP ownership on withdrawal
 *  - (solvency and add-liquidity accounting are covered in the assertion; this file focuses on LP ownership)
 */
contract TestPoolLiquidityAssertions is CredibleTest, Test {
    // Mock pool contract for testing
    MockPool public assertionAdopter;
    PoolLiquidityAssertions public assertion;

    function setUp() public {
        assertionAdopter = new MockPool();
        assertion = new PoolLiquidityAssertions();

        // Setup test environment
        vm.deal(address(0xBEEF), 100 ether);
    }

    function testAssertionRemoveLiquidityPasses() public {
        // Register assertion for removeLiquidity
        cl.assertion({
            adopter: address(assertionAdopter),
            createData: type(PoolLiquidityAssertions).creationCode,
            fnSelector: PoolLiquidityAssertions.assertionLpOwnershipOnWithdrawal.selector
        });

        // Execute valid liquidity removal transaction
        vm.prank(address(0xBEEF));
        assertionAdopter.removeLiquidity(
            payable(address(0xBEEF)), // receiver
            1, // pairIndex
            1000, // amount
            false, // useETH
            abi.encode(address(0xBEEF)) // data (Router always encodes msg.sender)
        );
    }

    function testAssertionRemoveLiquidityForAccountPasses() public {
        // Register assertion for removeLiquidity
        cl.assertion({
            adopter: address(assertionAdopter),
            createData: type(PoolLiquidityAssertions).creationCode,
            fnSelector: PoolLiquidityAssertions.assertionLpOwnershipOnWithdrawal.selector
        });

        // Execute valid liquidity removal for account transaction
        // The data contains the account address (msg.sender from Router)
        bytes memory data = abi.encode(address(0xCAFE)); // account address

        vm.prank(address(0xBEEF));
        assertionAdopter.removeLiquidity(
            payable(address(0xBEEF)), // receiver
            1, // pairIndex
            1000, // amount
            false, // useETH
            data // data contains account address
        );
    }

    function testAssertionRemoveLiquidityFailsZeroAmount() public {
        cl.assertion({
            adopter: address(assertionAdopter),
            createData: type(PoolLiquidityAssertions).creationCode,
            fnSelector: PoolLiquidityAssertions.assertionLpOwnershipOnWithdrawal.selector
        });

        // Execute invalid liquidity removal with zero amount
        vm.prank(address(0xBEEF));
        vm.expectRevert("LP1: Liquidity removal amount must be positive");
        assertionAdopter.removeLiquidity(
            payable(address(0xBEEF)), // receiver
            1, // pairIndex
            0, // amount (zero - should fail)
            false, // useETH
            abi.encode(address(0xBEEF)) // data (Router always encodes msg.sender)
        );
    }

    function testAssertionRemoveLiquidityFailsZeroReceiver() public {
        cl.assertion({
            adopter: address(assertionAdopter),
            createData: type(PoolLiquidityAssertions).creationCode,
            fnSelector: PoolLiquidityAssertions.assertionLpOwnershipOnWithdrawal.selector
        });

        // Execute invalid liquidity removal with zero receiver
        vm.prank(address(0xBEEF));
        vm.expectRevert("LP1: Receiver address cannot be zero");
        assertionAdopter.removeLiquidity(
            payable(address(0)), // receiver (zero address - should fail)
            1, // pairIndex
            1000, // amount
            false, // useETH
            abi.encode(address(0xBEEF)) // data (Router always encodes msg.sender)
        );
    }

    function testAssertionRemoveLiquidityFailsZeroPairIndex() public {
        cl.assertion({
            adopter: address(assertionAdopter),
            createData: type(PoolLiquidityAssertions).creationCode,
            fnSelector: PoolLiquidityAssertions.assertionLpOwnershipOnWithdrawal.selector
        });

        // Execute invalid liquidity removal with zero pair index
        vm.prank(address(0xBEEF));
        vm.expectRevert("LP1: Invalid pair index");
        assertionAdopter.removeLiquidity(
            payable(address(0xBEEF)), // receiver
            0, // pairIndex (zero - should fail)
            1000, // amount
            false, // useETH
            abi.encode(address(0xBEEF)) // data (Router always encodes msg.sender)
        );
    }

    function testAssertionRemoveLiquidityForAccountFailsZeroAmount() public {
        cl.assertion({
            adopter: address(assertionAdopter),
            createData: type(PoolLiquidityAssertions).creationCode,
            fnSelector: PoolLiquidityAssertions.assertionLpOwnershipOnWithdrawal.selector
        });

        // Execute invalid liquidity removal for account with zero amount
        bytes memory data = abi.encode(address(0xCAFE)); // account address

        vm.prank(address(0xBEEF));
        vm.expectRevert("LP1: Liquidity removal amount must be positive");
        assertionAdopter.removeLiquidity(
            payable(address(0xBEEF)), // receiver
            1, // pairIndex
            0, // amount (zero - should fail)
            false, // useETH
            data // data contains account address
        );
    }

    function testAssertionRemoveLiquidityForAccountFailsZeroAccount() public {
        cl.assertion({
            adopter: address(assertionAdopter),
            createData: type(PoolLiquidityAssertions).creationCode,
            fnSelector: PoolLiquidityAssertions.assertionLpOwnershipOnWithdrawal.selector
        });

        // Execute invalid liquidity removal for account with zero account
        bytes memory data = abi.encode(address(0)); // zero account address

        vm.prank(address(0xBEEF));
        vm.expectRevert("LP1: Owner address cannot be zero");
        assertionAdopter.removeLiquidity(
            payable(address(0xBEEF)), // receiver
            1, // pairIndex
            1000, // amount
            false, // useETH
            data // data contains zero account address
        );
    }

    function testAssertionRemoveLiquidityForAccountFailsZeroReceiver() public {
        // Execute invalid liquidity removal for account with zero receiver
        bytes memory data = abi.encode(address(0xCAFE)); // account address

        cl.assertion({
            adopter: address(assertionAdopter),
            createData: type(PoolLiquidityAssertions).creationCode,
            fnSelector: PoolLiquidityAssertions.assertionLpOwnershipOnWithdrawal.selector
        });

        vm.prank(address(0xBEEF));
        vm.expectRevert("LP1: Receiver address cannot be zero");
        assertionAdopter.removeLiquidity(
            payable(address(0)), // receiver (zero address - should fail)
            1, // pairIndex
            1000, // amount
            false, // useETH
            data // data contains account address
        );
    }
}

/**
 * @title Mock LP Token Contract
 * @dev Mock implementation of IERC20 for testing LP token balance checks
 */
contract MockLPToken {
    mapping(address => uint256) public balanceOf;

    constructor() {}

    function setBalance(address account, uint256 amount) external {
        balanceOf[account] = amount;
    }
}

/**
 * @title Mock Pool Contract
 * @dev Mock implementation of IPool for testing the assertion
 */
contract MockPool {
    // Mock pair data
    mapping(uint256 => IPool.Pair) public pairs;

    // Mock LP tokens for each pair
    MockLPToken public lpToken1;
    MockLPToken public lpToken2;

    constructor() {
        // Deploy mock LP tokens
        lpToken1 = new MockLPToken();
        lpToken2 = new MockLPToken();

        // Setup mock pairs with real mock LP token addresses
        pairs[1] = IPool.Pair({
            pairIndex: 1,
            indexToken: address(0x1234),
            stableToken: address(0x5678),
            pairToken: address(lpToken1),
            enable: true,
            kOfSwap: 1000,
            expectIndexTokenP: 5000,
            maxUnbalancedP: 1000,
            unbalancedDiscountRate: 100,
            addLpFeeP: 30,
            removeLpFeeP: 30
        });

        pairs[2] = IPool.Pair({
            pairIndex: 2,
            indexToken: address(0x2345),
            stableToken: address(0x6789),
            pairToken: address(lpToken2),
            enable: true,
            kOfSwap: 1000,
            expectIndexTokenP: 5000,
            maxUnbalancedP: 1000,
            unbalancedDiscountRate: 100,
            addLpFeeP: 30,
            removeLpFeeP: 30
        });

        // Set up mock LP token balances for test addresses
        lpToken1.setBalance(address(0xBEEF), 10000); // 0xBEEF has 10000 LP tokens for pair 1
        lpToken1.setBalance(address(0xCAFE), 10000); // 0xCAFE has 10000 LP tokens for pair 1
        lpToken2.setBalance(address(0xBEEF), 10000); // 0xBEEF has 10000 LP tokens for pair 2
        lpToken2.setBalance(address(0xCAFE), 10000); // 0xCAFE has 10000 LP tokens for pair 2
    }

    function removeLiquidity(
        address payable receiver,
        uint256 pairIndex,
        uint256 amount,
        bool useETH,
        bytes calldata data
    ) external returns (uint256, uint256, uint256) {
        // Mock implementation - just returns dummy values
        return (amount, amount, 0);
    }

    function getPair(uint256 pairIndex) external view returns (IPool.Pair memory) {
        return pairs[pairIndex];
    }

    /**
     * @dev Mock function to test multiple removeLiquidity calls in one transaction
     */
    function removeLiquidityMultiple(
        address payable[] calldata receivers,
        uint256[] calldata pairIndexes,
        uint256[] calldata amounts,
        bool[] calldata useETH,
        bytes[] calldata data
    ) external returns (uint256[] memory, uint256[] memory, uint256[] memory) {
        require(receivers.length == amounts.length, "Length mismatch");
        require(receivers.length == pairIndexes.length, "Length mismatch");
        require(receivers.length == useETH.length, "Length mismatch");
        require(receivers.length == data.length, "Length mismatch");

        uint256[] memory receivedIndexAmounts = new uint256[](receivers.length);
        uint256[] memory receivedStableAmounts = new uint256[](receivers.length);
        uint256[] memory feeAmounts = new uint256[](receivers.length);

        for (uint256 i = 0; i < receivers.length; i++) {
            // Call the single function for each set of parameters
            (receivedIndexAmounts[i], receivedStableAmounts[i], feeAmounts[i]) =
                this.removeLiquidity(receivers[i], pairIndexes[i], amounts[i], useETH[i], data[i]);
        }

        return (receivedIndexAmounts, receivedStableAmounts, feeAmounts);
    }
}
