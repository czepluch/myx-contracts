// SPDX-License-Identifier: MIT
pragma solidity ^0.8.13;

import {CredibleTest} from "credible-std/CredibleTest.sol";
import {Test} from "forge-std/Test.sol";
import {RoleManagerWhitelistAssertions} from "../src/RoleManagerWhitelistAssertions.a.sol";
import {RoleManager} from "../../contracts/RoleManager.sol";

// Tests invariants: Role grants/addAdmin are whitelisted; setRoleAdmin remains DEFAULT_ADMIN_ROLE
contract TestRoleManagerWhitelistAssertions is CredibleTest, Test {
    RoleManager public assertionAdopter;
    address[] private whitelist;
    address private allowed1 = address(0x1111);
    address private notAllowed = address(0x3333);

    function setUp() public {
        assertionAdopter = new RoleManager();
        // Make this test contract the DEFAULT_ADMIN_ROLE already via constructor
        whitelist.push(allowed1);
    }

    function _createData() internal view returns (bytes memory) {
        return abi.encodePacked(type(RoleManagerWhitelistAssertions).creationCode, abi.encode(whitelist));
    }

    function testGrantRoleWhitelistedPasses() public {
        cl.assertion({
            adopter: address(assertionAdopter),
            createData: _createData(),
            fnSelector: RoleManagerWhitelistAssertions.assertionAddAdminWhitelist.selector
        });

        // Use explicit wrapper hooked by the assertion
        assertionAdopter.addAdmin(allowed1);
        assertTrue(assertionAdopter.hasRole(assertionAdopter.DEFAULT_ADMIN_ROLE(), allowed1));
    }

    function testGrantRoleNonWhitelistedReverts() public {
        cl.assertion({
            adopter: address(assertionAdopter),
            createData: _createData(),
            fnSelector: RoleManagerWhitelistAssertions.assertionAddAdminWhitelist.selector
        });

        vm.expectRevert("RMG2: account not whitelisted");
        assertionAdopter.addAdmin(notAllowed);
    }

    function testSetRoleAdminInvalidReverts() public {
        // Prefetch constants BEFORE registering assertion to ensure next tx is the target call
        bytes32 poolAdmin = assertionAdopter.POOL_ADMIN_ROLE();
        bytes32 operator = assertionAdopter.OPERATOR_ROLE();

        cl.assertion({
            adopter: address(assertionAdopter),
            createData: _createData(),
            fnSelector: RoleManagerWhitelistAssertions.assertionSetRoleAdminRestricted.selector
        });

        vm.expectRevert("RMA1: invalid admin role");
        assertionAdopter.setRoleAdmin(poolAdmin, operator);
    }

    function testSetRoleAdminDefaultAdminPasses() public {
        // Prefetch constants BEFORE registering assertion
        bytes32 poolAdmin = assertionAdopter.POOL_ADMIN_ROLE();
        bytes32 defaultAdmin = assertionAdopter.DEFAULT_ADMIN_ROLE();

        cl.assertion({
            adopter: address(assertionAdopter),
            createData: _createData(),
            fnSelector: RoleManagerWhitelistAssertions.assertionSetRoleAdminRestricted.selector
        });

        assertionAdopter.setRoleAdmin(poolAdmin, defaultAdmin);
    }

    function testGrantRoleSelectorWhitelistedPasses() public {
        // Prefetch constant BEFORE registering assertion
        bytes32 defaultAdmin = assertionAdopter.DEFAULT_ADMIN_ROLE();

        cl.assertion({
            adopter: address(assertionAdopter),
            createData: _createData(),
            fnSelector: RoleManagerWhitelistAssertions.assertionGrantRoleWhitelist.selector
        });

        assertionAdopter.grantRole(defaultAdmin, allowed1);
        assertTrue(assertionAdopter.hasRole(defaultAdmin, allowed1));
    }

    function testGrantRoleSelectorNonWhitelistedReverts() public {
        // Prefetch constant BEFORE registering assertion
        bytes32 defaultAdmin = assertionAdopter.DEFAULT_ADMIN_ROLE();

        cl.assertion({
            adopter: address(assertionAdopter),
            createData: _createData(),
            fnSelector: RoleManagerWhitelistAssertions.assertionGrantRoleWhitelist.selector
        });

        vm.expectRevert("RMG2: account not whitelisted");
        assertionAdopter.grantRole(defaultAdmin, notAllowed);
    }
}
