# ORYN.FAMILY — Smart Contracts

Live Agent ID-gated mint on **BNB Smart Chain Mainnet (chainId 56)**.
Site: https://oryn.family/ — X: https://x.com/OrydotFamily

## Deployed contracts (BSC Mainnet)

| Contract | Address |
|---|---|
| OrynToken (ORYN) | 0x9599fd07ad1de244ede8e11680102d96988702f8 |
| OrynSafuMintV2 (mint) | 0x96135a41fa155752dc7154cdcaa480f2fbec1493 |
| OrynAgentIdGate (Agent ID adapter) | 0xcd245b57f7b0f65f03123226603a4c69393ab609 |

- BscScan: https://bscscan.com/address/0x9599fd07ad1de244ede8e11680102d96988702f8
- BscScan: https://bscscan.com/address/0x96135a41fa155752dc7154cdcaa480f2fbec1493
- Source verified on Sourcify (exact match, Nov 10, 2026). **Not audited.**

## What it does

- **OrynToken** — BEP-20, 18 decimals, fixed supply of 100,000,000,000 ORYN. No mint function.
- **OrynSafuMintV2** — the mint: free claim (one per wallet ever, 5,000 per round × 10 rounds, tiered amounts) and paid lots (1 lot = 1,100,000 ORYN for 0.0014 BNB, max 9 per wallet, 2,000 lots per round). Referral: 750,000 ORYN per lot, referral code is the referrer's Agent ID handle. Allocation: 45B free + 22B lots + 15B referral + 15B liquidity + 3B Team & Growth Reserve.
- **No-withdraw design (chosen by the project owner):** the mint has no function to withdraw collected BNB as cash. Its only exit is `openLiquidity()`, which pairs all BNB in the contract with ORYN on PancakeSwap V2 and sends the LP tokens to the burn address (locked forever).
- **Agent ID gate:** the mint only lets wallets holding a Binance Agent ID (`.ai`) claim or buy. The official `.ai` registry (0x60B9262456dE011F7d15a54CdD8c48bAaa8B022F) has no `hasAgentId`, so `OrynAgentIdGate` adapts it: `hasAgentId(account)` is true when `balanceOf(account) > 0` in the registry, fail-safe false.

## Usage (live)

- Free claims this round: 1,061 / 5,000 (as of Dec 7, 2026; 1,000 on Dec 1)
- Paid lots sold this round: 1 / 2,000
- Claim flow: copy one agent prompt from oryn.family, paste it to your Binance Agentic Wallet, preview and confirm. No wallet connect, no QR pairing, no seed phrase.

## Build

Solidity 0.8.20. `OrynSafuMintV2` is a single-file contract (compile-checked with solc 0.8.20).

## License

MIT — see LICENSE.
