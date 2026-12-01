// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

// Retrofit of CrossVmCheckout (original/CrossVmCheckout.sol), from
// qorechain/build-before-qday (MIT header), using Sera Bolt. Adoption example:
// only the shop owner's post-quantum key can place an order.
import {OnlyPQ} from "../../PQGuard.sol";

/// @title CrossVmCheckout
/// @notice An EVM /// @dev Sera Bolt retrofit: the owner's ML-DSA-87 signature authorises an order.
/// A failed bridge or Native call reverts everything, the nonce included.
contract CrossVmCheckoutPQ is OnlyPQ {
    /// The CrossVM bridge precompile.
    address public constant BRIDGE = 0x0000000000000000000000000000000000000901;
    /// Target VM 1 = QoreChain Native (CosmWasm).
    uint8 public constant NATIVE = 1;

    /// The Native receipts contract (bech32 qor1...). It must be on the
    /// bridge allowlist, which governance sets.
    string public receipts;
    /// The account whose registered ML-DSA-87 key authorises orders.
    address public immutable owner;
    /// Orders counted on the EVM side.
    uint256 public orders;

    event Ordered(uint256 indexed id, address indexed buyer, string note, bytes nativeReply);

    error BadNote();
    error EvmSideFailed();
    error BridgeCallFailed(bytes reason);
    error BridgeNotActive();

    constructor(string memory receiptsContract, address owner_) {
        receipts = receiptsContract;
        owner = owner_;
    }

    /// One order: count it here, and record a receipt on the Native side.
    /// With failAfter = true the EVM side fails AFTER the Native call
    /// succeeded, to show that the Native receipt is undone too.
    function checkout(string calldata note, bool failAfter, uint256 nonce, uint256 deadline, bytes calldata pqSig)
        external
        onlyPQ(owner, keccak256(abi.encode(note, failAfter)), nonce, deadline, pqSig)
        returns (bytes memory reply)
    {
        // The body moved to `_checkout`: with the guard's arguments added, one
        // function no longer fits Solidity's stack ("stack too deep").
        return _checkout(note, failAfter);
    }

    function _checkout(string calldata note, bool failAfter) private returns (bytes memory reply) {
        _checkNote(bytes(note));
        orders += 1;
        reply = _callNative(bytes(string.concat('{"record":{"note":"', note, '"}}')));
        if (failAfter) revert EvmSideFailed();
        // The buyer is the signer. `msg.sender` is now whoever relayed the call.
        emit Ordered(orders, owner, note, reply);
    }

    /// The Native contract refuses this call. The EVM order count goes up
    /// first, and is undone with the rest of the transaction.
    function checkoutNativeFails(uint256 nonce, uint256 deadline, bytes calldata pqSig)
        external
        onlyPQ(owner, bytes32(0), nonce, deadline, pqSig)
    {
        orders += 1;
        _callNative(bytes('{"fail":{}}'));
    }

    function _callNative(bytes memory payload) private returns (bytes memory) {
        (bool ok, bytes memory ret) =
            BRIDGE.call(abi.encodeWithSignature("executeCrossVMCall(uint8,string,bytes)", NATIVE, receipts, payload));
        if (!ok) revert BridgeCallFailed(ret);
        // Where the precompile is not active, the call "succeeds" with no data.
        if (ret.length == 0) revert BridgeNotActive();
        // The bridge answers with the Native reply ABI-encoded as `bytes`
        // (published interface); older nodes returned the raw bytes.
        if (ret.length >= 64 && uint256(bytes32(ret)) == 32) return abi.decode(ret, (bytes));
        return ret;
    }

    /// The note goes into a JSON string: 1 to 140 printable ASCII
    /// characters, no quote and no backslash, so it cannot change the message.
    function _checkNote(bytes memory n) private pure {
        if (n.length == 0 || n.length > 140) revert BadNote();
        for (uint256 i; i < n.length; ++i) {
            bytes1 b = n[i];
            if (b < 0x20 || b > 0x7e || b == '"' || b == "\\") revert BadNote();
        }
    }
}
