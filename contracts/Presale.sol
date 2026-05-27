// SPDX-License-Identifier: MIT
pragma solidity ^0.8.20;

import "@openzeppelin/contracts/access/Ownable.sol";
import "@openzeppelin/contracts/utils/ReentrancyGuard.sol";
import "@openzeppelin/contracts/utils/Pausable.sol";
import "./interfaces/IHSTToken.sol";
import "./VestingVault.sol";

/**
 * @title Presale
 * @notice HST 프리세일 3라운드. BNB로 구매 → VestingVault 베스팅 스케줄 등록.
 */
contract Presale is Ownable, ReentrancyGuard, Pausable {

    enum Round { SEED, PUBLIC_R1, PUBLIC_R2 }

    struct RoundConfig {
        uint256 pricePerHSTInBNB;
        uint256 hardCap;
        uint256 sold;
        uint256 cliffDuration;
        uint256 vestingDuration;
        uint256 tgePercent;
        uint256 maxPerWallet;
        bool    active;
    }

    IHSTToken    public immutable hstToken;
    VestingVault public immutable vestingVault;

    Round                         public currentRound;
    mapping(Round => RoundConfig) public rounds;
    mapping(address => mapping(Round => uint256)) public purchased;

    event TokensPurchased(address indexed buyer, Round indexed round, uint256 hstAmount, uint256 bnbPaid);
    event RoundActivated(Round round);

    constructor(address _hstToken, address _vestingVault) Ownable(msg.sender) {
        hstToken     = IHSTToken(_hstToken);
        vestingVault = VestingVault(_vestingVault);

        // Seed: ~$0.03, 클리프 6개월, 베스팅 18개월, TGE 0%
        rounds[Round.SEED] = RoundConfig({
            pricePerHSTInBNB: 50_000_000_000_000,
            hardCap:          50_000_000 * 10 ** 18,
            sold:             0,
            cliffDuration:    180 days,
            vestingDuration:  540 days,
            tgePercent:       0,
            maxPerWallet:     500_000 * 10 ** 18,
            active:           false
        });

        // Pub R1: ~$0.05, 클리프 3개월, 베스팅 12개월, TGE 0%
        rounds[Round.PUBLIC_R1] = RoundConfig({
            pricePerHSTInBNB: 83_333_333_333_333,
            hardCap:          100_000_000 * 10 ** 18,
            sold:             0,
            cliffDuration:    90 days,
            vestingDuration:  360 days,
            tgePercent:       0,
            maxPerWallet:     1_000_000 * 10 ** 18,
            active:           false
        });

        // Pub R2: ~$0.08, 클리프 없음, 베스팅 6개월, TGE 20%
        rounds[Round.PUBLIC_R2] = RoundConfig({
            pricePerHSTInBNB: 133_333_333_333_333,
            hardCap:          150_000_000 * 10 ** 18,
            sold:             0,
            cliffDuration:    0,
            vestingDuration:  180 days,
            tgePercent:       2000,
            maxPerWallet:     2_000_000 * 10 ** 18,
            active:           false
        });
    }

    function buyTokens() external payable nonReentrant whenNotPaused {
        RoundConfig storage r = rounds[currentRound];
        require(r.active,      "Round not active");
        require(msg.value > 0, "Send BNB");

        uint256 hstAmount = (msg.value * 10 ** 18) / r.pricePerHSTInBNB;
        require(hstAmount > 0, "Amount too small");
        require(r.sold + hstAmount <= r.hardCap, "Hard cap reached");
        require(
            purchased[msg.sender][currentRound] + hstAmount <= r.maxPerWallet,
            "Wallet cap exceeded"
        );

        r.sold += hstAmount;
        purchased[msg.sender][currentRound] += hstAmount;

        hstToken.approve(address(vestingVault), hstAmount);
        vestingVault.createSchedule(
            msg.sender,
            hstAmount,
            r.cliffDuration,
            r.vestingDuration,
            r.tgePercent
        );

        emit TokensPurchased(msg.sender, currentRound, hstAmount, msg.value);
    }

    function activateRound(Round round) external onlyOwner {
        if (rounds[currentRound].active) rounds[currentRound].active = false;
        rounds[round].active = true;
        currentRound = round;
        emit RoundActivated(round);
    }

    function deactivateCurrentRound() external onlyOwner {
        rounds[currentRound].active = false;
    }

    function setPrice(Round round, uint256 priceInBNB) external onlyOwner {
        rounds[round].pricePerHSTInBNB = priceInBNB;
    }

    function withdrawBNB() external onlyOwner {
        payable(owner()).transfer(address(this).balance);
    }

    function estimateHST(uint256 bnbAmount) external view returns (uint256) {
        RoundConfig storage r = rounds[currentRound];
        if (r.pricePerHSTInBNB == 0) return 0;
        return (bnbAmount * 10 ** 18) / r.pricePerHSTInBNB;
    }

    function pause()   external onlyOwner { _pause(); }
    function unpause() external onlyOwner { _unpause(); }
}
