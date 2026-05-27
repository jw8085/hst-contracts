// SPDX-License-Identifier: MIT
pragma solidity ^0.8.20;

import "@openzeppelin/contracts/access/Ownable.sol";
import "@openzeppelin/contracts/utils/ReentrancyGuard.sol";
import "./interfaces/IHSTToken.sol";

/**
 * @title StakingPool
 * @notice Daily Harvest의 50% 자동 스테이킹 + 30일 락.
 */
contract StakingPool is Ownable, ReentrancyGuard {
    IHSTToken public immutable hstToken;
    address   public miningCore;

    uint256 public constant LOCK_PERIOD = 30 days;
    uint256 public annualRewardRate = 1200; // basis points (12%)

    struct StakeInfo {
        uint256 amount;
        uint256 stakeTime;
        uint256 lastRewardTime;
        uint256 accruedRewards;
    }

    mapping(address => StakeInfo) public stakes;

    event Staked(address indexed user, uint256 amount);
    event Unstaked(address indexed user, uint256 principal, uint256 rewards);
    event MiningCoreSet(address miningCore);

    constructor(address _hstToken) Ownable(msg.sender) {
        hstToken = IHSTToken(_hstToken);
    }

    function setMiningCore(address _miningCore) external onlyOwner {
        miningCore = _miningCore;
        emit MiningCoreSet(_miningCore);
    }

    function setAnnualRewardRate(uint256 rateBps) external onlyOwner {
        require(rateBps <= 5000, "Max 50% APY");
        annualRewardRate = rateBps;
    }

    /**
     * @notice MiningCore가 토큰을 transfer 후 이 함수로 스테이크 기록.
     *         사용자가 직접 stake할 때도 호출 가능 (재채굴 5,000개 조건).
     */
    function recordStake(address user, uint256 amount) external {
        require(msg.sender == miningCore || msg.sender == user, "Unauthorized");
        require(amount > 0, "Amount zero");

        StakeInfo storage s = stakes[user];
        if (s.amount > 0) {
            s.accruedRewards += _pendingReward(s);
        }

        // 사용자 직접 호출 시 토큰 pull
        if (msg.sender == user) {
            require(hstToken.transferFrom(user, address(this), amount), "Transfer failed");
        }

        s.amount        += amount;
        s.stakeTime      = block.timestamp;
        s.lastRewardTime = block.timestamp;

        emit Staked(user, amount);
    }

    function unstake() external nonReentrant {
        StakeInfo storage s = stakes[msg.sender];
        require(s.amount > 0, "Nothing staked");
        require(block.timestamp >= s.stakeTime + LOCK_PERIOD, "Lock period active");

        uint256 rewards   = s.accruedRewards + _pendingReward(s);
        uint256 principal = s.amount;

        s.amount         = 0;
        s.accruedRewards = 0;
        s.stakeTime      = 0;
        s.lastRewardTime = 0;

        hstToken.transfer(msg.sender, principal + rewards);
        emit Unstaked(msg.sender, principal, rewards);
    }

    function getUserStakeInfo(address user) external view returns (uint256 amount, uint256 stakeTime) {
        return (stakes[user].amount, stakes[user].stakeTime);
    }

    function pendingReward(address user) external view returns (uint256) {
        StakeInfo storage s = stakes[user];
        return s.accruedRewards + _pendingReward(s);
    }

    function _pendingReward(StakeInfo storage s) internal view returns (uint256) {
        if (s.amount == 0) return 0;
        uint256 elapsed = block.timestamp - s.lastRewardTime;
        return (s.amount * annualRewardRate * elapsed) / (365 days * 10000);
    }
}
