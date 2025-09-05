// SPDX-License-Identifier: MIT
pragma solidity ^0.8.13;

import {Assertion} from "credible-std/Assertion.sol";
import {PhEvm} from "credible-std/PhEvm.sol";
import {RoleManager} from "../../contracts/RoleManager.sol";
import {AccessControl} from "openzeppelin-contracts/contracts/access/AccessControl.sol";

/**
 * @title RoleManager Whitelist & Admin Safety Assertions
 * @dev Invariants:
 *  - grantRole(bytes32,address) targets must be whitelisted (account whitelist)
 *  - addAdmin(address) targets must be whitelisted (wrapper path)
 *  - setRoleAdmin(bytes32,bytes32) must keep DEFAULT_ADMIN_ROLE as admin
 *
 * Strategy:
 *  - Observe calls on RoleManager and OZ AccessControl via selectors
 *  - Decode target accounts/roles from inputs and enforce invariants
 *  - Avoid selector ambiguity by explicitly hooking RoleManager.addAdmin(address)
 */
contract RoleManagerWhitelistAssertions is Assertion {
    // Internal whitelist of allowed accounts for role updates
    mapping(address => bool) private whitelistedAccounts;

    constructor(address[] memory initialWhitelist) {
        for (uint256 i = 0; i < initialWhitelist.length; i++) {
            whitelistedAccounts[initialWhitelist[i]] = true;
        }
    }

    function triggers() external view override {
        // Trigger when roles are granted (covers direct OZ grantRole calls)
        registerCallTrigger(this.assertionGrantRoleWhitelist.selector, AccessControl.grantRole.selector);

        // Trigger when role admin mapping is changed
        registerCallTrigger(this.assertionSetRoleAdminRestricted.selector, RoleManager.setRoleAdmin.selector);

        // Trigger wrapper addAdmin(address) as an explicit surface for admin additions
        registerCallTrigger(this.assertionAddAdminWhitelist.selector, RoleManager.addAdmin.selector);
    }
    /**
     * @dev Assertion: grantRole(bytes32,address) must target a whitelisted account
     * Note: This covers direct OZ AccessControl.grantRole calls. In some setups,
     * inherited selectors may be harder to observe; addAdmin is also enforced.
     */

    function assertionGrantRoleWhitelist() external {
        RoleManager roleManager = RoleManager(ph.getAssertionAdopter());

        PhEvm.CallInputs[] memory calls = ph.getAllCallInputs(address(roleManager), AccessControl.grantRole.selector);
        for (uint256 i = 0; i < calls.length; i++) {
            PhEvm.CallInputs memory call = calls[i];
            (, address account) = abi.decode(call.input, (bytes32, address));

            require(account != address(0), "RMG1: zero account");
            require(whitelistedAccounts[account], "RMG2: account not whitelisted");
        }
    }

    // Note: We intentionally hook specifically into RoleManager.addAdmin(address)
    // to avoid selector ambiguity with inherited grantRole. This ensures reliable
    // trigger execution in environments where inherited function tracing differs.

    /**
     * @dev Assertion: addAdmin(address) must target a whitelisted account
     * Rationale: Even though grantRole enforces caller permissions via AccessControl,
     * we further require new admins be from our whitelist.
     */
    function assertionAddAdminWhitelist() external {
        RoleManager roleManager = RoleManager(ph.getAssertionAdopter());

        PhEvm.CallInputs[] memory calls = ph.getAllCallInputs(address(roleManager), RoleManager.addAdmin.selector);
        for (uint256 i = 0; i < calls.length; i++) {
            PhEvm.CallInputs memory call = calls[i];
            // Decode (address admin)
            (address admin) = abi.decode(call.input, (address));
            require(admin != address(0), "RMG1: zero account");
            require(whitelistedAccounts[admin], "RMG2: account not whitelisted");
        }
    }

    /**
     * @dev Assertion: setRoleAdmin(bytes32 role, bytes32 adminRole) must keep DEFAULT_ADMIN_ROLE
     * Rationale: Changing a role's admin can enable privilege escalation. While the protocol
     * relies on AccessControl's checks, this assertion enforces that role admin remains
     * DEFAULT_ADMIN_ROLE to prevent unexpected rewiring.
     */
    function assertionSetRoleAdminRestricted() external {
        RoleManager roleManager = RoleManager(ph.getAssertionAdopter());

        PhEvm.CallInputs[] memory calls = ph.getCallInputs(address(roleManager), RoleManager.setRoleAdmin.selector);
        for (uint256 i = 0; i < calls.length; i++) {
            PhEvm.CallInputs memory call = calls[i];
            // Decode (bytes32 role, bytes32 adminRole)
            (, bytes32 adminRole) = abi.decode(call.input, (bytes32, bytes32));

            require(adminRole == roleManager.DEFAULT_ADMIN_ROLE(), "RMA1: invalid admin role");
        }
    }

    /*
     * Note: For full coverage of access control changes, similar whitelist
     * checks should be implemented for all role updates and admin changes in
     * the RoleManager (e.g., grant/revoke flows like add/remove Admin/PoolAdmin/
     * Operator/Keeper/Treasurer, and setRoleAdmin). Those can be added as
     * additional assertion functions with corresponding registerCallTrigger
     * entries following the same pattern used above.
     */
}
