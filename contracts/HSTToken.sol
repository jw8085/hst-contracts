// SPDX-License-Identifier: MIT
pragma solidity ^0.8.20;

import "@openzeppelin/contracts/token/ERC20/ERC20.sol";
import "@openzeppelin/contracts/token/ERC20/extensions/ERC20Burnable.sol";
import "@openzeppelin/contracts/token/ERC20/extensions/ERC20Pausable.sol";
import "@openzeppelin/contracts/access/AccessControl.sol";

/**
 * @title HSTToken — Heliostar Token (BEP-20 / ERC-20)
 * @notice 총 발행량 10억 고정. DEX 매도 시 2% 자동 번.
 */
contract HSTToken is ERC20, ERC20Burnable, ERC20Pausable, AccessControl {
    bytes32 public constant PAUSER_ROLE = keccak256("PAUSER_ROLE");

    uint256 public constant MAX_SUPPLY = 1_000_000_000 * 10 ** 18;
    uint256 public constant BURN_RATE  = 200; // 2% = 200 / 10000

    mapping(address => bool) public isDexPair;

    event DexPairSet(address indexed pair, bool status);

    constructor() ERC20("Heliostar Token", "HST") {
        _grantRole(DEFAULT_ADMIN_ROLE, msg.sender);
        _grantRole(PAUSER_ROLE, msg.sender);
        _mint(msg.sender, MAX_SUPPLY);
    }

    function setDexPair(address pair, bool status) external onlyRole(DEFAULT_ADMIN_ROLE) {
        isDexPair[pair] = status;
        emit DexPairSet(pair, status);
    }

    function pause()   external onlyRole(PAUSER_ROLE) { _pause(); }
    function unpause() external onlyRole(PAUSER_ROLE) { _unpause(); }

    // ─── OZ 5.x: _transfer는 non-virtual → _update 오버라이드 ────────────────
    // DEX 페어로 전송(= 매도) 시 2% 자동 번
    function _update(
        address from,
        address to,
        uint256 value
    ) internal override(ERC20, ERC20Pausable) {
        if (from != address(0) && isDexPair[to] && value > 0) {
            uint256 burnAmt = (value * BURN_RATE) / 10000;
            // burn 후 잔액 차감 → 이후 transfer 잔액 충분히 남음
            ERC20Pausable._update(from, address(0), burnAmt);
            ERC20Pausable._update(from, to, value - burnAmt);
        } else {
            ERC20Pausable._update(from, to, value);
        }
    }
}
