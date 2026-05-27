// SPDX-License-Identifier: MIT
pragma solidity ^0.8.20;

import "@openzeppelin/contracts/access/Ownable.sol";
import "@openzeppelin/contracts/utils/ReentrancyGuard.sol";
import "@openzeppelin/contracts/utils/Pausable.sol";
import "./interfaces/IHSTToken.sol";
import "./StakingPool.sol";

/**
 * @title MiningCore
 * @notice HST 메인 계정 채굴 + Daily Harvest + 11레벨 가속 + 재채굴 자동화.
 */
contract MiningCore is Ownable, ReentrancyGuard, Pausable {

    uint256 public constant ACCOUNT_ALLOCATION    = 10_000 * 10 ** 18;
    uint256 public constant INITIAL_MINING_PERIOD = 180 days;
    uint256 public constant MIN_MINING_PERIOD     = 90 days;
    uint256 public constant ACCEL_PER_REFERRAL    = 5 days;
    uint256 public constant MAX_LEVELS            = 11;
    uint256 public constant MAX_DRIP_ACCUMULATION = 7 days;
    uint256 public constant REMINING_STAKE_MIN    = 5_000 * 10 ** 18;
    uint256 public constant REMINING_COOLDOWN     = 30 days;

    IHSTToken   public immutable hstToken;
    StakingPool public immutable stakingPool;

    uint256 public accountPriceBNB;
    uint256 public totalAccounts;

    struct MainAccount {
        address owner;
        uint256 totalAllocation;
        uint256 claimed;
        uint256 startTime;
        uint256 miningPeriod;
        uint256 lastClaimTime;
        bool    miningActive;
        bool    reminingPending;
        address referrer;
    }

    struct UserConditions {
        bool    kycApproved;
        bool    deviceVerified;
        bool    daoViolation;
        uint256 lastReminingTime;
    }

    mapping(address => MainAccount)    public accounts;
    mapping(address => UserConditions) public conditions;
    mapping(address => address[])      public referrals;

    event AccountCreated(address indexed user, address indexed referrer);
    event DripClaimed(address indexed user, uint256 immediate, uint256 staked);
    event MiningCompleted(address indexed user);
    event ReminingStarted(address indexed user);
    event Accelerated(address indexed beneficiary, uint8 level, uint256 newPeriodDays);

    constructor(
        address _hstToken,
        address _stakingPool,
        uint256 _accountPriceBNB
    ) Ownable(msg.sender) {
        hstToken        = IHSTToken(_hstToken);
        stakingPool     = StakingPool(_stakingPool);
        accountPriceBNB = _accountPriceBNB;
    }

    function createAccount(address referrer) external payable nonReentrant whenNotPaused {
        require(msg.value >= accountPriceBNB,        "Insufficient BNB");
        require(accounts[msg.sender].startTime == 0, "Account already exists");
        require(msg.sender != referrer,              "Cannot self-refer");

        if (referrer != address(0) && accounts[referrer].startTime == 0) {
            referrer = address(0);
        }

        MainAccount storage acc = accounts[msg.sender];
        acc.owner           = msg.sender;
        acc.totalAllocation = ACCOUNT_ALLOCATION;
        acc.startTime       = block.timestamp;
        acc.miningPeriod    = INITIAL_MINING_PERIOD;
        acc.lastClaimTime   = block.timestamp;
        acc.miningActive    = true;
        acc.referrer        = referrer;

        totalAccounts++;

        if (referrer != address(0)) {
            referrals[referrer].push(msg.sender);
            _propagateAcceleration(referrer, 0);
        }

        if (msg.value > accountPriceBNB) {
            payable(msg.sender).transfer(msg.value - accountPriceBNB);
        }

        emit AccountCreated(msg.sender, referrer);
    }

    function claimDrip() external nonReentrant whenNotPaused {
        MainAccount storage acc = accounts[msg.sender];
        require(acc.miningActive,                  "Mining not active");
        require(acc.claimed < acc.totalAllocation, "Fully claimed");

        uint256 elapsed = block.timestamp - acc.lastClaimTime;
        if (elapsed > MAX_DRIP_ACCUMULATION) elapsed = MAX_DRIP_ACCUMULATION;

        uint256 perSecond = acc.totalAllocation / acc.miningPeriod;
        uint256 claimable = perSecond * elapsed;
        uint256 remaining = acc.totalAllocation - acc.claimed;
        if (claimable > remaining) claimable = remaining;
        require(claimable > 0, "Nothing to claim yet");

        acc.claimed      += claimable;
        acc.lastClaimTime = block.timestamp;

        if (acc.claimed >= acc.totalAllocation) {
            acc.miningActive    = false;
            acc.reminingPending = true;
            emit MiningCompleted(msg.sender);
        }

        uint256 immediate = claimable / 2;
        uint256 toStake   = claimable - immediate;

        hstToken.transfer(msg.sender, immediate);
        hstToken.transfer(address(stakingPool), toStake);
        stakingPool.recordStake(msg.sender, toStake);

        emit DripClaimed(msg.sender, immediate, toStake);
    }

    function requestRemining() external nonReentrant {
        MainAccount storage   acc  = accounts[msg.sender];
        UserConditions storage cond = conditions[msg.sender];

        require(acc.reminingPending,  "Mining not complete");
        require(cond.kycApproved,    "Condition: KYC required");
        require(cond.deviceVerified, "Condition: device verification required");
        require(!cond.daoViolation,  "Condition: DAO violation flag active");
        require(
            block.timestamp >= cond.lastReminingTime + REMINING_COOLDOWN,
            "Condition: 30-day cooldown active"
        );

        (uint256 staked, uint256 stakeStart) = stakingPool.getUserStakeInfo(msg.sender);
        require(staked >= REMINING_STAKE_MIN, "Condition: need 5,000 HST staked");
        require(
            block.timestamp >= stakeStart + REMINING_COOLDOWN,
            "Condition: stake must be held 30 days"
        );

        acc.totalAllocation = ACCOUNT_ALLOCATION;
        acc.claimed         = 0;
        acc.startTime       = block.timestamp;
        acc.lastClaimTime   = block.timestamp;
        acc.miningActive    = true;
        acc.reminingPending = false;

        cond.lastReminingTime = block.timestamp;

        emit ReminingStarted(msg.sender);
    }

    // ─── View ─────────────────────────────────────────────────────────────────

    function claimableNow(address user) external view returns (uint256) {
        MainAccount storage acc = accounts[user];
        if (!acc.miningActive || acc.claimed >= acc.totalAllocation) return 0;
        uint256 elapsed = block.timestamp - acc.lastClaimTime;
        if (elapsed > MAX_DRIP_ACCUMULATION) elapsed = MAX_DRIP_ACCUMULATION;
        uint256 claimable = (acc.totalAllocation / acc.miningPeriod) * elapsed;
        uint256 remaining = acc.totalAllocation - acc.claimed;
        return claimable > remaining ? remaining : claimable;
    }

    function referralCount(address user) external view returns (uint256) {
        return referrals[user].length;
    }

    // ─── Admin ────────────────────────────────────────────────────────────────

    function setAccountPrice(uint256 priceBNB)       external onlyOwner { accountPriceBNB = priceBNB; }
    function setKYC(address user, bool v)            external onlyOwner { conditions[user].kycApproved   = v; }
    function setDeviceVerified(address user, bool v) external onlyOwner { conditions[user].deviceVerified = v; }
    function setDaoViolation(address user, bool v)   external onlyOwner { conditions[user].daoViolation  = v; }

    function withdrawBNB() external onlyOwner {
        payable(owner()).transfer(address(this).balance);
    }

    function pause()   external onlyOwner { _pause(); }
    function unpause() external onlyOwner { _unpause(); }

    // ─── Internal ─────────────────────────────────────────────────────────────

    function _propagateAcceleration(address beneficiary, uint8 level) internal {
        if (level >= MAX_LEVELS) return;
        MainAccount storage acc = accounts[beneficiary];
        if (!acc.miningActive) return;

        if (acc.miningPeriod > MIN_MINING_PERIOD + ACCEL_PER_REFERRAL) {
            acc.miningPeriod -= ACCEL_PER_REFERRAL;
        } else {
            acc.miningPeriod = MIN_MINING_PERIOD;
        }

        emit Accelerated(beneficiary, level, acc.miningPeriod / 1 days);

        if (acc.referrer != address(0)) {
            _propagateAcceleration(acc.referrer, level + 1);
        }
    }
}
