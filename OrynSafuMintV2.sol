// SPDX-License-Identifier: MIT
pragma solidity ^0.8.20;

/**
 * $ORYN SAFU-style Mint — Agent ID mint contract for oryn.fun (BNB Smart Chain)
 *
 * DRAFT v1 for BSC TESTNET testing first. NOT audited.
 * Do NOT use on mainnet with real money without a professional audit.
 *
 * =====================================================================
 * !!! WARNING — FREE-MINT RANDOMNESS IS NOT SECURE !!!
 * The High/Mid/Low tier for a free claim is drawn with keccak256 over
 * block data (prevrandao / timestamp / sender). On a real chain this can
 * be predicted or influenced, so people could game which tier they get.
 * This is ONLY a simple draft for testnet testing of the flow.
 * For production, the tier must come from a safe design — for example a
 * fixed registration-order list decided off-chain, or a VRF (random
 * oracle). And the whole contract needs a professional audit first.
 * =====================================================================
 *
 * How it matches the website (safu-style page):
 * - PAID MINT: 1 lot = 0.0014 BNB, 1 lot = 1,100,000 ORYN.
 *   Max 9 lots per wallet (total, all rounds). 2,000 lots per round,
 *   10 rounds = 20,000 lots = 22B ORYN (the "Mint pool").
 *   A round advances automatically when it sells out.
 * - REFERRAL: the buyer's referrer gets 750,000 ORYN per lot, paid
 *   immediately from the referral pool (20,000 lots x 750K = 15B max).
 *   On this site the referral code is the Agent ID handle, but on-chain a
 *   referral can only be a wallet address, so buyLots takes the
 *   referrer's ADDRESS (the website resolves handle -> address, or the
 *   agent passes the address it knows).
 * - FREE MINT: 10 rounds x 5,000 claims. ONE free claim per wallet, ever.
 *   Each claim pays a High / Mid / Low amount for that round (table in
 *   the constructor below, copied exactly from the website table).
 *   Draw chances: High 5% / Mid 25% / Low 70%. A round advances
 *   automatically after 5,000 claims. Total free pool = 45B ORYN.
 * - AGENT ID GATE: the owner can set an identity contract address that
 *   answers `hasAgentId(address) returns (bool)`. While it is set
 *   (non-zero), both claimFree() and buyLots() require the caller to
 *   hold an Agent ID. While it is zero (default), the check is SKIPPED,
 *   so the flow can be tested on testnet without an identity contract.
 *
 * FUNDING: after deploying, the deployer must send 97B ORYN to this
 * contract: 45B free + 22B mint + 15B referral + 15B liquidity = 97B.
 * Only the 3B Team & Growth Reserve stays in the deployer wallet.
 * (Decision 2026-11-10: NO BNB withdrawal in V2 — see openLiquidity.)
 */

// ---------------------------------------------------------------------
// SINGLE-CONTRACT VERSION for Remix: this file contains ONLY the
// OrynSafuMint contract (no separate interface contracts), so Remix's
// Deploy list shows exactly one name: OrynSafuMint. Token and Agent ID
// calls are made with low-level calls instead of interfaces. The rules
// and numbers are IDENTICAL to OrynSafuMint.sol.
//
// V2 CHANGES (2026-11-10, Imran's decision): the BNB withdrawal
// functions are REMOVED. Collected BNB can never be taken out as cash
// by anyone, including the owner. Its only exit is openLiquidity(),
// which pairs ALL of it with ORYN on PancakeSwap and sends the LP
// tokens to the burn address — liquidity locked forever.
// Constructor now takes TWO arguments: (tokenAddress, routerAddress).
// Fund this contract with 97B ORYN (82B pools + 15B liquidity).
// ---------------------------------------------------------------------
contract OrynSafuMint {
    // ---------- Paid mint rules (exact website numbers) ----------
    uint256 public constant LOT_PRICE = 1400000000000000; // 0.0014 BNB, in wei
    uint256 public constant TOKENS_PER_LOT = 1_100_000; // whole ORYN per lot
    uint256 public constant MAX_LOTS_PER_WALLET = 9;
    uint256 public constant LOTS_PER_ROUND = 2000;
    uint256 public constant REFERRAL_PER_LOT = 750_000; // whole ORYN per lot to referrer

    // ---------- Shared rules ----------
    uint256 public constant TOTAL_ROUNDS = 10;
    uint256 public constant CLAIMS_PER_FREE_ROUND = 5000;
    uint256 public constant TOKEN_UNIT = 10 ** 18; // ORYN has 18 decimals

    // Pool sizes in whole tokens: 45B free + 22B mint + 15B referral = 82B funding.
    uint256 public constant FREE_POOL = 45_000_000_000;
    uint256 public constant MINT_POOL = 22_000_000_000;
    uint256 public constant REFERRAL_POOL = 15_000_000_000;

    // ---------- State ----------
    address public owner;
    address public immutable token; // the $ORYN token (OrynToken)
    address public identityContract; // zero = Agent ID check skipped (see header)
    address public immutable router; // PancakeSwap V2 router, set per network at deploy
    address public constant BURN_ADDRESS = 0x000000000000000000000000000000000000dEaD;
    bool public liquidityOpened;
    uint256 public liquidityBnbPaired; // total BNB ever paired into the pool
    uint256 public liquidityTokensPaired; // whole ORYN ever paired into the pool
    bool public paused;

    uint256 public paidRound = 1; // current paid round, 1..10 (11 = all rounds finished)
    uint256 public lotsSoldThisRound;
    uint256 public totalLotsSold;
    uint256 public mintPoolPaidOut; // in token base units (whole x 10^18)
    uint256 public referralPaidTotal; // in token base units (whole x 10^18)

    uint256 public freeRound = 1; // current free round, 1..10 (11 = free mint finished)
    uint256 public freeClaimsThisRound;
    uint256 public freePoolPaidOut; // in token base units (whole x 10^18)

    mapping(address => uint256) public lotsBought; // per-wallet paid lots (all rounds)
    mapping(address => bool) public hasFreeClaimed; // one free claim per wallet, ever
    mapping(address => uint256) public referralEarned; // per-referrer tokens received

    // Free-mint amounts per round, in WHOLE tokens: [round][tier], tier 0=Low, 1=Mid, 2=High.
    uint256[3][10] public freeAmounts;

    // Simple reentrancy guard.
    bool private _locked;

    // ---------- Events ----------
    event Bought(address indexed buyer, address indexed referrer, uint256 round, uint256 qty, uint256 paidWei, uint256 tokensReceived);
    event ReferralPaid(address indexed referrer, address indexed buyer, uint256 amount);
    event FreeClaimed(address indexed claimer, uint256 round, uint8 tier, uint256 amount); // tier: 0=Low, 1=Mid, 2=High
    event PaidRoundAdvanced(uint256 fromRound, uint256 toRound);
    event FreeRoundAdvanced(uint256 fromRound, uint256 toRound);
    event IdentityContractSet(address identityContract);
    event Paused(bool isPaused);
    event LiquidityOpened(uint256 bnbAmount, uint256 tokenAmountWhole, address lpDestination);
    event TokensRescued(address indexed tokenAddress, address indexed to, uint256 amount);

    modifier onlyOwner() {
        require(msg.sender == owner, "Not owner");
        _;
    }

    modifier nonReentrant() {
        require(!_locked, "Reentrant call");
        _locked = true;
        _;
        _locked = false;
    }

    constructor(address tokenAddress, address routerAddress) {
        require(tokenAddress != address(0), "Token address required");
        require(routerAddress != address(0), "Router address required");
        owner = msg.sender;
        router = routerAddress;
        token = tokenAddress;

        // Free-mint table, copied EXACTLY from the website (whole tokens).
        // Each row: Low / Mid / High for that round.
        freeAmounts[0] = [1_290_000, 2_520_000, 5_400_000]; // Round 1
        freeAmounts[1] = [1_000_000, 1_960_000, 4_200_000]; // Round 2
        freeAmounts[2] = [857_000, 1_680_000, 3_600_000]; //   Round 3
        freeAmounts[3] = [714_000, 1_400_000, 3_000_000]; //   Round 4
        freeAmounts[4] = [643_000, 1_260_000, 2_700_000]; //   Round 5
        freeAmounts[5] = [500_000, 980_000, 2_100_000]; //     Round 6
        freeAmounts[6] = [429_000, 840_000, 1_800_000]; //     Round 7
        freeAmounts[7] = [357_000, 700_000, 1_500_000]; //     Round 8
        freeAmounts[8] = [357_000, 700_000, 1_500_000]; //     Round 9
        freeAmounts[9] = [286_000, 560_000, 1_200_000]; //     Round 10
    }

    // =================================================================
    //  PAID MINT
    // =================================================================

    /// Buy `qty` lots with BNB. Payment must be EXACT: qty x 0.0014 BNB.
    /// `referrer` = referrer wallet address, or address(0) for none.
    /// Referrer cannot be the buyer. Referral reward is paid immediately.
    function buyLots(uint256 qty, address referrer) external payable nonReentrant {
        require(!paused, "Paused");
        require(qty > 0, "Qty must be at least 1");
        _requireAgentId(msg.sender);
        require(paidRound <= TOTAL_ROUNDS, "All rounds sold out");
        require(lotsBought[msg.sender] + qty <= MAX_LOTS_PER_WALLET, "Max 9 lots per wallet");
        require(lotsSoldThisRound + qty <= LOTS_PER_ROUND, "Not enough lots left this round");
        require(msg.value == qty * LOT_PRICE, "Exact payment required: qty x 0.0014 BNB");

        uint256 tokenAmount = qty * TOKENS_PER_LOT * TOKEN_UNIT;

        // Referral reward (only if the referral pool still has room; with the
        // round caps above it cannot run out before the mint pool does).
        bool validReferrer = referrer != address(0) && referrer != msg.sender;
        uint256 referralReward = 0;
        if (validReferrer && referralPaidTotal + qty * REFERRAL_PER_LOT * TOKEN_UNIT <= REFERRAL_POOL * TOKEN_UNIT) {
            referralReward = qty * REFERRAL_PER_LOT * TOKEN_UNIT;
        }

        require(_tokenBalance(address(this)) >= tokenAmount + referralReward, "Mint contract not funded enough");

        // --- Effects (state first, transfers after) ---
        uint256 thisRound = paidRound;
        lotsBought[msg.sender] += qty;
        lotsSoldThisRound += qty;
        totalLotsSold += qty;
        mintPoolPaidOut += tokenAmount;

        bool roundSoldOut = lotsSoldThisRound == LOTS_PER_ROUND;
        if (roundSoldOut) {
            paidRound += 1; // becomes 11 after round 10 = finished
            lotsSoldThisRound = 0;
        }

        if (referralReward > 0) {
            referralPaidTotal += referralReward;
            referralEarned[referrer] += referralReward;
        }

        // --- Interactions ---
        require(_tokenTransfer(msg.sender, tokenAmount), "Token transfer failed");
        if (referralReward > 0) {
            require(_tokenTransfer(referrer, referralReward), "Referral transfer failed");
            emit ReferralPaid(referrer, msg.sender, referralReward);
        }

        emit Bought(msg.sender, validReferrer ? referrer : address(0), thisRound, qty, msg.value, tokenAmount);
        if (roundSoldOut) {
            emit PaidRoundAdvanced(thisRound, paidRound);
        }
    }

    // =================================================================
    //  FREE MINT
    // =================================================================

    /// Claim the one free mint for this wallet. Tier (Low/Mid/High) is drawn
    /// at claim time: High 5% / Mid 25% / Low 70%.
    /// WARNING: the draw uses block data and is NOT secure — see header.
    function claimFree() external nonReentrant {
        require(!paused, "Paused");
        _requireAgentId(msg.sender);
        require(freeRound <= TOTAL_ROUNDS, "Free mint finished");
        require(!hasFreeClaimed[msg.sender], "Already claimed free mint");

        // --- Draw the tier (NOT secure randomness — draft only, see header) ---
        uint256 roll = uint256(
            keccak256(abi.encodePacked(block.prevrandao, block.timestamp, msg.sender, freeClaimsThisRound, address(this)))
        ) % 100;
        uint8 tier; // 0 = Low, 1 = Mid, 2 = High
        if (roll < 5) {
            tier = 2; // High: 5%
        } else if (roll < 30) {
            tier = 1; // Mid: 25%
        } else {
            tier = 0; // Low: 70%
        }
        uint256 amount = freeAmounts[freeRound - 1][tier] * TOKEN_UNIT;
        require(_tokenBalance(address(this)) >= amount, "Free pool not funded enough");

        // --- Effects ---
        uint256 thisRound = freeRound;
        hasFreeClaimed[msg.sender] = true;
        freeClaimsThisRound += 1;
        freePoolPaidOut += amount;

        bool roundFull = freeClaimsThisRound == CLAIMS_PER_FREE_ROUND;
        if (roundFull) {
            freeRound += 1; // becomes 11 after round 10 = finished
            freeClaimsThisRound = 0;
        }

        // --- Interactions ---
        require(_tokenTransfer(msg.sender, amount), "Token transfer failed");

        emit FreeClaimed(msg.sender, thisRound, tier, amount);
        if (roundFull) {
            emit FreeRoundAdvanced(thisRound, freeRound);
        }
    }

    // =================================================================
    //  VIEW FUNCTIONS (for the website #stats section)
    // =================================================================

    /// Current paid round (1..10). Returns 11 when all paid rounds are finished.
    function currentPaidRound() external view returns (uint256) {
        return paidRound;
    }

    /// Current free round (1..10). Returns 11 when the free mint is finished.
    function currentFreeRound() external view returns (uint256) {
        return freeRound;
    }

    /// ORYN left in the mint pool, in token base units (whole x 10^18).
    function mintPoolRemaining() external view returns (uint256) {
        return MINT_POOL * TOKEN_UNIT - mintPoolPaidOut;
    }

    /// ORYN left in the free pool, in token base units (whole x 10^18).
    function freePoolRemaining() external view returns (uint256) {
        return FREE_POOL * TOKEN_UNIT - freePoolPaidOut;
    }

    /// ORYN left in the referral pool, in token base units (whole x 10^18).
    function referralPoolRemaining() external view returns (uint256) {
        return REFERRAL_POOL * TOKEN_UNIT - referralPaidTotal;
    }

    /// Free-mint amounts for a round (1..10), in WHOLE tokens.
    function freeAmountsForRound(uint256 round) external view returns (uint256 low, uint256 mid, uint256 high) {
        require(round >= 1 && round <= TOTAL_ROUNDS, "Bad round");
        low = freeAmounts[round - 1][0];
        mid = freeAmounts[round - 1][1];
        high = freeAmounts[round - 1][2];
    }

    /// Does this wallet hold an Agent ID? True while no identity contract is set.
    function hasAgentId(address account) external view returns (bool) {
        if (identityContract == address(0)) return true;
        return _hasAgentId(account);
    }

    // =================================================================
    //  OWNER FUNCTIONS
    // =================================================================

    /// Set the Agent ID identity contract. Set to address(0) to turn the
    /// Agent ID check OFF (useful while testing on testnet).
    function setIdentityContract(address identityAddress) external onlyOwner {
        identityContract = identityAddress;
        emit IdentityContractSet(identityAddress);
    }

    /// Skip the rest of the current paid round. Unsold lots in the skipped
    /// round are lost — rounds are simple windows, lots do not carry over.
    function advancePaidRound() external onlyOwner {
        require(paidRound <= TOTAL_ROUNDS, "Paid mint finished");
        uint256 from = paidRound;
        paidRound += 1;
        lotsSoldThisRound = 0;
        emit PaidRoundAdvanced(from, paidRound);
    }

    /// Skip the rest of the current free round and start the next one.
    function advanceFreeRound() external onlyOwner {
        require(freeRound <= TOTAL_ROUNDS, "Free mint finished");
        uint256 from = freeRound;
        freeRound += 1;
        freeClaimsThisRound = 0;
        emit FreeRoundAdvanced(from, freeRound);
    }

    function pause() external onlyOwner {
        paused = true;
        emit Paused(true);
    }

    function unpause() external onlyOwner {
        paused = false;
        emit Paused(false);
    }

    /// Withdraw collected BNB (from lot sales) to a treasury address.
    /// Open (or top up) the PancakeSwap liquidity pool.
    /// Pairs ALL BNB held by this contract with `tokenAmountWhole` ORYN
    /// and sends the LP tokens straight to the BURN address — the
    /// liquidity is locked forever. There is deliberately NO function
    /// in this contract that pays BNB out to any wallet: the owner
    /// cannot withdraw the collected BNB as cash, ever.
    /// First call: tokenAmountWhole = 15,000,000,000 (the 15B liquidity
    /// allocation). Later calls work only if extra ORYN (beyond the
    /// free / mint / referral pools) was sent to this contract first.
    function openLiquidity(uint256 tokenAmountWhole) external onlyOwner nonReentrant {
        require(tokenAmountWhole > 0, "No tokens");
        uint256 bnbAmount = address(this).balance;
        require(bnbAmount > 0, "No BNB collected yet");
        uint256 tokenAmount = tokenAmountWhole * TOKEN_UNIT;
        // Liquidity ORYN must come from the spare balance only — never
        // out of the free / mint / referral pools.
        uint256 reserved = (FREE_POOL * TOKEN_UNIT - freePoolPaidOut)
            + (MINT_POOL * TOKEN_UNIT - mintPoolPaidOut)
            + (REFERRAL_POOL * TOKEN_UNIT - referralPaidTotal);
        require(_tokenBalance(address(this)) >= reserved + tokenAmount, "Not enough spare ORYN for liquidity");
        require(_callApprove(router, tokenAmount), "Approve failed");
        (bool ok, ) = router.call{value: bnbAmount}(
            abi.encodeWithSignature(
                "addLiquidityETH(address,uint256,uint256,uint256,address,uint256)",
                token, tokenAmount, 0, 0, BURN_ADDRESS, block.timestamp + 1200
            )
        );
        require(ok, "Add liquidity failed");
        liquidityOpened = true;
        liquidityBnbPaired += bnbAmount;
        liquidityTokensPaired += tokenAmountWhole;
        emit LiquidityOpened(bnbAmount, tokenAmountWhole, BURN_ADDRESS);
    }

    /// Rescue tokens sent to this contract by mistake.
    /// NOTE: $ORYN itself can NOT be rescued — it is the pools' money and
    /// stays locked for free / mint / referral payouts. Only other tokens
    /// (sent here by accident) can be rescued by the owner.
    function rescueOtherTokens(address otherToken, address to, uint256 amount) external onlyOwner {
        require(otherToken != token, "Cannot rescue ORYN");
        require(to != address(0), "Bad address");
        require(_callTransfer(otherToken, to, amount), "Rescue failed");
        emit TokensRescued(otherToken, to, amount);
    }

    // =================================================================
    //  INTERNAL
    // =================================================================

    /// Agent ID gate. Skipped completely while identityContract is zero.
    function _requireAgentId(address account) internal view {
        if (identityContract == address(0)) return; // check OFF (testnet testing)
        require(_hasAgentId(account), "Agent ID required");
    }

    /// Low-level ERC-20 transfer on any token address. Returns the
    /// token's own success flag (a missing return value counts as OK,
    /// like some older tokens).
    function _callTransfer(address tokenAddr, address to, uint256 amount) internal returns (bool) {
        (bool ok, bytes memory data) = tokenAddr.call(
            abi.encodeWithSignature("transfer(address,uint256)", to, amount)
        );
        if (!ok) return false;
        if (data.length == 0) return true;
        return abi.decode(data, (bool));
    }

    /// Low-level ERC-20 approve on the $ORYN token.
    function _callApprove(address spender, uint256 amount) internal returns (bool) {
        (bool ok, bytes memory data) = token.call(
            abi.encodeWithSignature("approve(address,uint256)", spender, amount)
        );
        if (!ok) return false;
        if (data.length == 0) return true;
        return abi.decode(data, (bool));
    }

    /// Transfer of the $ORYN token held by this contract.
    function _tokenTransfer(address to, uint256 amount) internal returns (bool) {
        return _callTransfer(token, to, amount);
    }

    /// $ORYN balance of any account, read from the token contract.
    function _tokenBalance(address account) internal view returns (uint256) {
        (bool ok, bytes memory data) = token.staticcall(
            abi.encodeWithSignature("balanceOf(address)", account)
        );
        require(ok && data.length == 32, "Token balance read failed");
        return abi.decode(data, (uint256));
    }

    /// Ask the identity contract whether an account holds an Agent ID.
    function _hasAgentId(address account) internal view returns (bool) {
        (bool ok, bytes memory data) = identityContract.staticcall(
            abi.encodeWithSignature("hasAgentId(address)", account)
        );
        if (!ok || data.length != 32) return false;
        return abi.decode(data, (bool));
    }
}
