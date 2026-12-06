// SPDX-License-Identifier: MIT
pragma solidity ^0.8.20;

/**
 * $ORYN Token — the coin for oryn.fun (BNB Smart Chain, BEP-20 / ERC-20)
 *
 * DRAFT for BSC TESTNET testing first. NOT audited.
 * Do NOT use on mainnet with real money without a professional audit.
 *
 * Simple rules:
 * - Name "ORYN", symbol "ORYN", 18 decimals.
 * - Total supply is EXACTLY 100,000,000,000 (100B) tokens.
 * - The full supply is created ONCE, in the constructor, to the deployer wallet.
 * - There is NO mint function. Nobody can ever create more $ORYN.
 *
 * Self-contained: no external imports, so it compiles in plain Remix as-is.
 */
contract OrynToken {
    string public name = "ORYN";
    string public symbol = "ORYN";
    uint8 public decimals = 18;
    uint256 public totalSupply;

    address public owner;
    mapping(address => uint256) public balanceOf;
    mapping(address => mapping(address => uint256)) public allowance;

    event Transfer(address indexed from, address indexed to, uint256 amount);
    event Approval(address indexed tokenOwner, address indexed spender, uint256 amount);

    constructor() {
        owner = msg.sender;
        // 100B tokens with 18 decimals = 100,000,000,000 * 10^18 base units.
        // Minted once, here, to the deployer. After this, supply never changes.
        totalSupply = 100_000_000_000 * 10 ** 18;
        balanceOf[msg.sender] = totalSupply;
        emit Transfer(address(0), msg.sender, totalSupply);
    }

    function transfer(address to, uint256 amount) external returns (bool) {
        _transfer(msg.sender, to, amount);
        return true;
    }

    function approve(address spender, uint256 amount) external returns (bool) {
        allowance[msg.sender][spender] = amount;
        emit Approval(msg.sender, spender, amount);
        return true;
    }

    function transferFrom(address from, address to, uint256 amount) external returns (bool) {
        uint256 allowed = allowance[from][msg.sender];
        require(allowed >= amount, "Allowance too low");
        if (allowed != type(uint256).max) {
            allowance[from][msg.sender] = allowed - amount;
        }
        _transfer(from, to, amount);
        return true;
    }

    function _transfer(address from, address to, uint256 amount) internal {
        require(to != address(0), "Bad address");
        require(balanceOf[from] >= amount, "Balance too low");
        balanceOf[from] -= amount;
        balanceOf[to] += amount;
        emit Transfer(from, to, amount);
    }
}
