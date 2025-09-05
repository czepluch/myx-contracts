// SPDX-License-Identifier: MIT
pragma solidity ^0.8.13;

import {Assertion} from "credible-std/Assertion.sol";
import {PhEvm} from "credible-std/PhEvm.sol";
import {AddressesProvider} from "../../contracts/AddressesProvider.sol";

/**
 * @title AddressesProvider Whitelist Assertions
 * @dev Invariant: ROLE_MANAGER changes must only target whitelisted addresses.
 *
 * Scope:
 *  - Dedicated setter: AddressesProvider.setRolManager(address)
 *  - Generic setter: AddressesProvider.setAddress(bytes32,address) when id == "ROLE_MANAGER"
 *
 * Strategy:
 *  - For each matching call in the triggering tx, decode the new address
 *  - Require the new address is non-zero and present in our internal whitelist
 *  - Optionally verify post-call state matches the expected new value
 */
contract AddressesProviderWhitelistAssertions is Assertion {
    mapping(address => bool) private whitelistedAccounts;

    // bytes32 identifier for ROLE_MANAGER in AddressesProvider
    bytes32 private constant ROLE_MANAGER_ID = bytes32("ROLE_MANAGER");

    constructor(address[] memory initialWhitelist) {
        for (uint256 i = 0; i < initialWhitelist.length; i++) {
            whitelistedAccounts[initialWhitelist[i]] = true;
        }
    }

    function triggers() external view override {
        // Dedicated setter
        registerCallTrigger(this.assertionRoleManagerWhitelistOnSet.selector, AddressesProvider.setRolManager.selector);
        // Generic setter path
        registerCallTrigger(
            this.assertionRoleManagerWhitelistOnSetAddress.selector, AddressesProvider.setAddress.selector
        );
    }

    function assertionRoleManagerWhitelistOnSet() external {
        AddressesProvider provider = AddressesProvider(ph.getAssertionAdopter());
        PhEvm.CallInputs[] memory calls = ph.getCallInputs(address(provider), AddressesProvider.setRolManager.selector);
        for (uint256 i = 0; i < calls.length; i++) {
            PhEvm.CallInputs memory call = calls[i];
            (address newRoleManager) = abi.decode(call.input, (address));
            require(newRoleManager != address(0), "RM1: zero address");
            require(whitelistedAccounts[newRoleManager], "RM2: roleManager not whitelisted");
            ph.forkPostCall(call.id);
            require(provider.roleManager() == newRoleManager, "RM3: roleManager mismatch");
        }
    }

    function assertionRoleManagerWhitelistOnSetAddress() external {
        AddressesProvider provider = AddressesProvider(ph.getAssertionAdopter());
        PhEvm.CallInputs[] memory calls = ph.getCallInputs(address(provider), AddressesProvider.setAddress.selector);
        for (uint256 i = 0; i < calls.length; i++) {
            PhEvm.CallInputs memory call = calls[i];
            (bytes32 id, address newAddress) = abi.decode(call.input, (bytes32, address));
            if (id == ROLE_MANAGER_ID) {
                require(newAddress != address(0), "RM4: zero address");
                require(whitelistedAccounts[newAddress], "RM5: roleManager not whitelisted");
                ph.forkPostCall(call.id);
                require(provider.roleManager() == newAddress, "RM6: roleManager mismatch");
            }
        }
    }
}
