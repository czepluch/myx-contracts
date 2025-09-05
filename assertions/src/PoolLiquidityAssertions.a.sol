// SPDX-License-Identifier: MIT
pragma solidity ^0.8.13;

import {Assertion} from "credible-std/Assertion.sol";
import {PhEvm} from "credible-std/PhEvm.sol";
import {IPool} from "../../contracts/interfaces/IPool.sol";
import {IPoolView} from "../../contracts/interfaces/IPoolView.sol";
import {IAddressesProvider} from "../../contracts/interfaces/IAddressesProvider.sol";
import {IPriceFeed} from "../../contracts/interfaces/IPriceFeed.sol";
import {IERC20} from "forge-std/interfaces/IERC20.sol";

interface IPoolAccessors {
    function poolView() external view returns (address);
    function ADDRESS_PROVIDER() external view returns (address);
}

/**
 * @title Pool Liquidity Assertions
 * @dev Invariants covered (orthogonal, each in its own function):
 *  - LP ownership on withdrawal: owner encoded in data must have >= amount of LP
 *  - Solvency on withdrawal: vault must have sufficient token liquidity for receives + fees
 *  - Add-liquidity accounting: LP mint and vault deltas must match expected outputs (incl. slip/fees)
 *
 */
contract PoolLiquidityAssertions is Assertion {
    /**
     * @dev Register triggers for liquidity removal functions
     */
    function triggers() external view override {
        // Separate triggers for orthogonal invariants
        registerCallTrigger(this.assertionLpOwnershipOnWithdrawal.selector, IPool.removeLiquidity.selector);
        registerCallTrigger(this.assertionLpSolvencyOnWithdrawal.selector, IPool.removeLiquidity.selector);
        registerCallTrigger(this.assertionAddLiquidityAccounting.selector, IPool.addLiquidity.selector);
    }

    /**
     * @dev Assertion: LP ownership on withdrawal (single-invariant)
     * Ensures the owner encoded in data has >= amount of LP for the pair.
     */
    function assertionLpOwnershipOnWithdrawal() external {
        IPool pool = IPool(ph.getAssertionAdopter());

        // Get all removeLiquidity calls in this transaction
        PhEvm.CallInputs[] memory calls = ph.getCallInputs(address(pool), IPool.removeLiquidity.selector);

        // Validate ALL removeLiquidity calls in the transaction
        for (uint256 i = 0; i < calls.length; i++) {
            PhEvm.CallInputs memory call = calls[i];

            // Decode function parameters: (address payable, uint256, uint256, bool, bytes)
            (address receiver, uint256 pairIndex, uint256 amount, bool useETH, bytes memory data) =
                abi.decode(call.input, (address, uint256, uint256, bool, bytes));

            // Fork to the state before the call
            ph.forkPreCall(call.id);

            // Validate parameters
            require(amount > 0, "LP1: Liquidity removal amount must be positive");
            require(receiver != address(0), "LP1: Receiver address cannot be zero");
            require(pairIndex > 0, "LP1: Invalid pair index");

            // Extract the owner from data (removeLiquidity and removeLiquidityForAccount encode the address here)
            address owner = abi.decode(data, (address));

            // Inline LP ownership validation (single-invariant)
            require(owner != address(0), "LP1: Owner address cannot be zero");
            IPool.Pair memory pair = pool.getPair(pairIndex);
            require(pair.pairToken != address(0), "LP1: Invalid pair token address");
            IERC20 lpToken = IERC20(pair.pairToken);
            uint256 userBalance = lpToken.balanceOf(owner);
            require(userBalance >= amount, "LP1: Insufficient LP token balance");
        }
    }

    /**
     * @dev Assertion: Pool must be solvent for the LP withdrawal
     * Focuses solely on solvency invariant for removeLiquidity calls
     */
    function assertionLpSolvencyOnWithdrawal() external {
        IPool pool = IPool(ph.getAssertionAdopter());

        // Get all removeLiquidity calls in this transaction
        PhEvm.CallInputs[] memory calls = ph.getCallInputs(address(pool), IPool.removeLiquidity.selector);

        for (uint256 i = 0; i < calls.length; i++) {
            PhEvm.CallInputs memory call = calls[i];

            // Decode function parameters: (address payable, uint256, uint256, bool, bytes)
            (, uint256 pairIndex, uint256 amount,,) = abi.decode(call.input, (address, uint256, uint256, bool, bytes));

            // Inline per-token solvency checks for this withdrawal (single-invariant)
            require(pairIndex > 0, "LPS: invalid pairIndex");
            require(amount > 0, "LPS: zero lpAmount");

            IPool.Pair memory pair = pool.getPair(pairIndex);
            IPool.Vault memory vault = pool.getVault(pairIndex);

            // Available amounts per token
            uint256 availableIndex = vault.indexTotalAmount > vault.indexReservedAmount
                ? vault.indexTotalAmount - vault.indexReservedAmount
                : 0;
            uint256 availableStable = vault.stableTotalAmount > vault.stableReservedAmount
                ? vault.stableTotalAmount - vault.stableReservedAmount
                : 0;

            // Resolve price via primary oracle
            address addressProviderAddr = IPoolAccessors(address(pool)).ADDRESS_PROVIDER();
            IAddressesProvider addressProvider = IAddressesProvider(addressProviderAddr);
            uint256 price = IPriceFeed(addressProvider.priceOracle()).getPriceSafely(pair.indexToken);

            // Expected receive and fees via PoolView
            address poolViewAddr = IPoolAccessors(address(pool)).poolView();
            (
                uint256 receiveIndexTokenAmount,
                uint256 receiveStableTokenAmount,
                /* uint256 feeAmount */
                , // not required here
                uint256 feeIndexTokenAmount,
                uint256 feeStableTokenAmount
            ) = IPoolView(poolViewAddr).getReceivedAmount(pairIndex, amount, price);

            require(
                receiveIndexTokenAmount + feeIndexTokenAmount <= availableIndex,
                "LPS1: insufficient index token liquidity"
            );
            require(
                receiveStableTokenAmount + feeStableTokenAmount <= availableStable,
                "LPS2: insufficient stable token liquidity"
            );
        }
    }

    /**
     * @dev Assertion: Add-liquidity accounting must be consistent
     * Compares expected mint and vault deltas with post-call state for each addLiquidity call
     */
    function assertionAddLiquidityAccounting() external {
        IPool pool = IPool(ph.getAssertionAdopter());

        // Gather addLiquidity calls to the pool
        PhEvm.CallInputs[] memory calls = ph.getCallInputs(address(pool), IPool.addLiquidity.selector);

        for (uint256 i = 0; i < calls.length; i++) {
            PhEvm.CallInputs memory call = calls[i];

            // Decode: (address recipient, uint256 _pairIndex, uint256 _indexAmount, uint256 _stableAmount, bytes data)
            (address recipient, uint256 pairIndex, uint256 indexAmount, uint256 stableAmount, bytes memory data) =
                abi.decode(call.input, (address, uint256, uint256, uint256, bytes));

            require(recipient != address(0), "AL1: zero recipient");
            require(pairIndex > 0, "AL1: invalid pairIndex");
            require(indexAmount > 0 || stableAmount > 0, "AL1: zero deposit");

            // Snapshot pre-call state
            ph.forkPreCall(call.id);
            IPool.Pair memory pair = pool.getPair(pairIndex);
            IPool.Vault memory preVault = pool.getVault(pairIndex);
            uint256 preLpSupply = IERC20(pair.pairToken).totalSupply();

            // Resolve price via oracle
            address addressProviderAddr = IPoolAccessors(address(pool)).ADDRESS_PROVIDER();
            IAddressesProvider addressProvider = IAddressesProvider(addressProviderAddr);
            uint256 price = IPriceFeed(addressProvider.priceOracle()).getPriceSafely(pair.indexToken);

            // Expected outputs via PoolView
            address poolViewAddr = IPoolAccessors(address(pool)).poolView();
            (
                uint256 mintAmount,
                address slipToken,
                uint256 slipAmount,
                uint256 indexFeeAmount,
                uint256 stableFeeAmount,
                uint256 afterFeeIndexAmount,
                uint256 afterFeeStableAmount
            ) = IPoolView(poolViewAddr).getMintLpAmount(pairIndex, indexAmount, stableAmount, price);

            // Snapshot post-call state
            ph.forkPostCall(call.id);
            IPool.Vault memory postVault = pool.getVault(pairIndex);
            uint256 postLpSupply = IERC20(pair.pairToken).totalSupply();

            // LP totalSupply delta must equal mintAmount
            require(postLpSupply == preLpSupply + mintAmount, "AL2: LP supply delta mismatch");

            // Compute expected vault deltas including slip credit
            uint256 expectedIndexDelta = afterFeeIndexAmount;
            uint256 expectedStableDelta = afterFeeStableAmount;
            if (slipAmount > 0) {
                if (slipToken == pair.indexToken) {
                    expectedIndexDelta += slipAmount;
                } else if (slipToken == pair.stableToken) {
                    expectedStableDelta += slipAmount;
                }
            }

            // Vault deltas must match expected values
            require(
                postVault.indexTotalAmount == preVault.indexTotalAmount + expectedIndexDelta,
                "AL3: index vault delta mismatch"
            );
            require(
                postVault.stableTotalAmount == preVault.stableTotalAmount + expectedStableDelta,
                "AL4: stable vault delta mismatch"
            );
        }
    }
}
