// SPDX-License-Identifier: MIT
pragma solidity ^0.8.13;

import {CredibleTest} from "credible-std/CredibleTest.sol";
import {Test} from "forge-std/Test.sol";
import {AddressesProviderWhitelistAssertions} from "../src/AddressesProviderWhitelistAssertions.a.sol";
import {AddressesProvider} from "../../contracts/AddressesProvider.sol";

// Tests the invariant: ROLE_MANAGER updates via AddressesProvider must target whitelisted addresses
contract TestAddressesProviderWhitelistAssertions is CredibleTest, Test {
    AddressesProvider public assertionAdopter;

    address[] private whitelist;
    address private allowed1 = address(0x1111);
    address private allowed2 = address(0x2222);
    address private notAllowed = address(0x3333);

    function setUp() public {
        assertionAdopter = new AddressesProvider(address(0xBEEF), address(0xABCD));
        whitelist.push(allowed1);
        whitelist.push(allowed2);
    }

    function _createData() internal view returns (bytes memory) {
        return abi.encodePacked(type(AddressesProviderWhitelistAssertions).creationCode, abi.encode(whitelist));
    }

    function testSetRolManagerWhitelistedPasses() public {
        cl.assertion({
            adopter: address(assertionAdopter),
            createData: _createData(),
            fnSelector: AddressesProviderWhitelistAssertions.assertionRoleManagerWhitelistOnSet.selector
        });

        assertionAdopter.setRolManager(allowed1);
        assertEq(assertionAdopter.roleManager(), allowed1, "roleManager not updated to allowed1");
    }

    function testSetRolManagerNonWhitelistedReverts() public {
        cl.assertion({
            adopter: address(assertionAdopter),
            createData: _createData(),
            fnSelector: AddressesProviderWhitelistAssertions.assertionRoleManagerWhitelistOnSet.selector
        });

        vm.expectRevert("RM2: roleManager not whitelisted");
        assertionAdopter.setRolManager(notAllowed);
    }

    function testSetAddressRoleManagerWhitelistedPasses() public {
        cl.assertion({
            adopter: address(assertionAdopter),
            createData: _createData(),
            fnSelector: AddressesProviderWhitelistAssertions.assertionRoleManagerWhitelistOnSetAddress.selector
        });

        assertionAdopter.setAddress(bytes32("ROLE_MANAGER"), allowed2);
        assertEq(assertionAdopter.roleManager(), allowed2, "roleManager not updated to allowed2");
    }

    function testSetAddressRoleManagerNonWhitelistedReverts() public {
        cl.assertion({
            adopter: address(assertionAdopter),
            createData: _createData(),
            fnSelector: AddressesProviderWhitelistAssertions.assertionRoleManagerWhitelistOnSetAddress.selector
        });

        vm.expectRevert("RM5: roleManager not whitelisted");
        assertionAdopter.setAddress(bytes32("ROLE_MANAGER"), notAllowed);
    }
}
