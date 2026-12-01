// SPDX-License-Identifier: Apache-2.0
pragma solidity ^0.8.24;

import {PQTest} from "../contracts/testing/PQTest.sol";
import {PQPrecompiles} from "../contracts/PQPrecompiles.sol";
import {IQorePQC} from "../contracts/interfaces/IQorePQC.sol";

/// The mocks must behave like the testnet precompiles, or the suite proves nothing.
contract KitTest is PQTest {
    IQorePQC internal constant VERIFY = IQorePQC(0x0000000000000000000000000000000000000a01);

    function setUp() public {
        installPQMocks();
    }

    function test_mockVerifiesRealSignatures() public {
        PQKey memory k = pqKey("kit");
        bytes memory sig = pqSign(k, "hello");
        assertEq(k.publicKey.length, 2592);
        assertEq(sig.length, 4627);
        assertTrue(VERIFY.pqcVerify(k.publicKey, sig, "hello"));
        assertFalse(VERIFY.pqcVerify(k.publicKey, sig, "hellp"));
        assertFalse(VERIFY.pqcVerify(pqKey("other").publicKey, sig, "hello"));
    }

    function test_mockAnswersFalseOnMalformedInput() public view {
        assertFalse(VERIFY.pqcVerify("", "", ""));
        assertFalse(VERIFY.pqcVerify(new bytes(2592), hex"1234", hex"11"));
        assertFalse(VERIFY.pqcVerify(new bytes(2592), new bytes(4627), ""));
    }
}
