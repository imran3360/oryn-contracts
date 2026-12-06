// SPDX-License-Identifier: MIT
pragma solidity ^0.8.20;

/// @title OrynAgentIdGate — adapter between OrynSafuMint's Agent ID gate
///        (which calls hasAgentId(address)) and the official .ai identity
///        registry on BNB Smart Chain (an ERC-721 name registry that
///        answers balanceOf / handleOf, NOT hasAgentId).
/// @notice hasAgentId(account) == true  <=>  the account holds at least
///         one .ai Agent ID NFT in the registry. Fail-safe: any failed or
///         malformed registry answer reads as "no Agent ID".
contract OrynAgentIdGate {
    /// The .ai identity registry (same contract AKITA's sale reads via agentIds()).
    address public constant REGISTRY = 0x60B9262456dE011F7d15a54CdD8c48bAaa8B022F;

    function hasAgentId(address account) external view returns (bool) {
        (bool ok, bytes memory data) = REGISTRY.staticcall(
            abi.encodeWithSignature("balanceOf(address)", account)
        );
        if (!ok || data.length < 32) return false;
        return abi.decode(data, (uint256)) > 0;
    }
}
