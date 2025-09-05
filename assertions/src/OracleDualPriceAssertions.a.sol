// SPDX-License-Identifier: MIT
pragma solidity ^0.8.13;

import {Assertion} from "credible-std/Assertion.sol";
import {PhEvm} from "credible-std/PhEvm.sol";
import {IAddressesProvider} from "../../contracts/interfaces/IAddressesProvider.sol";
import {IPriceFeed} from "../../contracts/interfaces/IPriceFeed.sol";
import {IIndexPriceFeed} from "../../contracts/interfaces/IIndexPriceFeed.sol";
import {IOraclePriceFeed} from "../../contracts/interfaces/IOraclePriceFeed.sol";
import {PositionManager} from "../../contracts/core/PositionManager.sol";
import {ExecutionLogic} from "../../contracts/core/logic/ExecutionLogic.sol";

/**
 * @title Oracle Dual-Price Consistency Assertions
 * @dev Invariant: Within a single tx, for every token whose price is READ from the oracles,
 *      the primary oracle price and the index oracle price must not change between pre-tx and post-tx.
 *
 * Strategy:
 *  - Collect tokens by tracing getPriceSafely/getPrice calls during the tx
 *  - If the tx includes explicit oracle updates (Pyth historical or Index update), skip enforcement
 *  - For each collected token, compare pre/post-tx prices on both oracles and require equality
 */
interface IAddressProviderAccessor {
    function ADDRESS_PROVIDER() external view returns (IAddressesProvider);
}

contract OracleDualPriceAssertions is Assertion {
    // Selectors used for detection across the tx
    bytes4 private constant GET_PRICE_SAFE_SELECTOR = IPriceFeed.getPriceSafely.selector;
    bytes4 private constant GET_PRICE_SELECTOR = IPriceFeed.getPrice.selector;
    bytes4 private constant UPDATE_INDEX_PRICE_SELECTOR = IIndexPriceFeed.updatePrice.selector;
    bytes4 private constant UPDATE_PYTH_HIST_SELECTOR = IOraclePriceFeed.updateHistoricalPrice.selector;

    function triggers() external view override {
        // One adopter per assertion: PositionManager only
        registerCallTrigger(this.assertionOraclePricesInvariant.selector, PositionManager.increasePosition.selector);
        registerCallTrigger(this.assertionOraclePricesInvariant.selector, PositionManager.decreasePosition.selector);
        // Note: To cover ExecutionLogic, create a separate assertion contract with identical logic
    }

    /**
     * @dev Assertion: Oracle prices must remain constant within a tx for all tokens read
     * Skips if tx contained explicit oracle updates.
     */
    function assertionOraclePricesInvariant() external {
        IAddressProviderAccessor acc = IAddressProviderAccessor(ph.getAssertionAdopter());
        IAddressesProvider ap = acc.ADDRESS_PROVIDER();
        address priceOracle = ap.priceOracle();
        address indexOracle = ap.indexPriceOracle();

        // If tx updates oracle state, skip (executor path)
        if (_txContainsOracleUpdates(priceOracle, indexOracle)) {
            return;
        }

        // Collect tokens read from both oracles within this transaction
        address[] memory tokensRead = _collectTokensUsed(priceOracle, indexOracle);

        for (uint256 i = 0; i < tokensRead.length; i++) {
            // Compare pre/post-tx prices for each token
            ph.forkPreTx();
            address t = tokensRead[i];
            if (t == address(0)) continue; // sparse packing guard

            uint256 prePrimary = IPriceFeed(priceOracle).getPriceSafely(t);
            uint256 preIndex = IIndexPriceFeed(indexOracle).getPrice(t);

            ph.forkPostTx();
            uint256 postPrimary = IPriceFeed(priceOracle).getPriceSafely(t);
            uint256 postIndex = IIndexPriceFeed(indexOracle).getPrice(t);

            require(prePrimary == postPrimary, "ORC1: primary oracle changed intratx");
            require(preIndex == postIndex, "ORC2: index oracle changed intratx");
        }
    }

    function _txContainsOracleUpdates(address priceOracle, address indexOracle) private view returns (bool) {
        // Detect explicit oracle update calls in the same tx and skip enforcement
        // so we don't flag legitimate update operations (e.g., executor flows).
        // Index oracle explicit updates
        PhEvm.CallInputs[] memory idxUpdates = ph.getAllCallInputs(indexOracle, UPDATE_INDEX_PRICE_SELECTOR);
        if (idxUpdates.length > 0) return true;

        // Primary oracle historical updates (liquidations/backtracking)
        PhEvm.CallInputs[] memory pythHist = ph.getAllCallInputs(priceOracle, UPDATE_PYTH_HIST_SELECTOR);
        if (pythHist.length > 0) return true;

        return false;
    }

    /**
     * @dev Collect all token addresses whose prices were READ from the oracles during this transaction.
     * How it works:
     *  - Scans the tx for calls to the primary oracle's getPriceSafely(address) and the index oracle's
     *    getPrice(address) using the Credible Layer call-tracing cheatcodes.
     *  - Decodes the single address parameter from each call input to recover the token being priced.
     *  - Combines and de-duplicates the token list (simple in-place dedupe, small arrays expected).
     * The returned set is then used to compare pre/post-tx prices and enforce intra-tx stability.
     */
    function _collectTokensUsed(address priceOracle, address indexOracle) private view returns (address[] memory) {
        // Gather tokens from both oracles' getPrice calls
        PhEvm.CallInputs[] memory primaryReads = ph.getAllCallInputs(priceOracle, GET_PRICE_SAFE_SELECTOR);
        PhEvm.CallInputs[] memory indexReads = ph.getAllCallInputs(indexOracle, GET_PRICE_SELECTOR);

        uint256 n = primaryReads.length + indexReads.length;
        address[] memory tokens = new address[](n);
        uint256 k = 0;

        for (uint256 i = 0; i < primaryReads.length; i++) {
            (address token) = abi.decode(primaryReads[i].input, (address));
            tokens[k++] = token;
        }
        for (uint256 j = 0; j < indexReads.length; j++) {
            (address token2) = abi.decode(indexReads[j].input, (address));
            tokens[k++] = token2;
        }

        // De-duplicate in-place (small arrays expected)
        for (uint256 i2 = 0; i2 < k; i2++) {
            for (uint256 j2 = i2 + 1; j2 < k; j2++) {
                if (tokens[i2] == tokens[j2]) tokens[j2] = address(0);
            }
        }
        return tokens;
    }
}
