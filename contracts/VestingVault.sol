// SPDX-License-Identifier: MIT
pragma solidity ^0.8.20;

import "@openzeppelin/contracts/access/Ownable.sol";
import "@openzeppelin/contracts/utils/ReentrancyGuard.sol";
import "./interfaces/IHSTToken.sol";

/**
 * @title VestingVault
 * @notice 프리세일 3라운드 락업 + 선형 베스팅.
 */
contract VestingVault is Ownable, ReentrancyGuard {
    IHSTToken public immutable hstToken;
    address   public presale;

    struct VestingSchedule {
        uint256 totalAmount;
        uint256 tgeAmount;   // TGE 즉시 수령분
        uint256 cliffEnd;    // 클리프 종료
        uint256 vestingEnd;  // 베스팅 완료
        uint256 claimed;
    }

    mapping(address => VestingSchedule[]) public schedules;

    event ScheduleCreated(address indexed user, uint256 totalAmount, uint256 tgeAmount);
    event VestedClaimed(address indexed user, uint256 amount);

    constructor(address _hstToken) Ownable(msg.sender) {
        hstToken = IHSTToken(_hstToken);
    }

    function setPresale(address _presale) external onlyOwner {
        presale = _presale;
    }

    function createSchedule(
        address user,
        uint256 totalAmount,
        uint256 cliffDuration,
        uint256 vestingDuration,
        uint256 tgePercent
    ) external {
        require(msg.sender == presale || msg.sender == owner(), "Unauthorized");
        require(totalAmount > 0, "Amount zero");

        hstToken.transferFrom(msg.sender, address(this), totalAmount);

        uint256 tgeAmt = (totalAmount * tgePercent) / 10000;

        schedules[user].push(VestingSchedule({
            totalAmount: totalAmount,
            tgeAmount:   tgeAmt,
            cliffEnd:    block.timestamp + cliffDuration,
            vestingEnd:  block.timestamp + cliffDuration + vestingDuration,
            claimed:     0
        }));

        emit ScheduleCreated(user, totalAmount, tgeAmt);
    }

    function claimAll() external nonReentrant {
        VestingSchedule[] storage list = schedules[msg.sender];
        uint256 total;

        for (uint256 i = 0; i < list.length; i++) {
            uint256 c = _claimable(list[i]);
            if (c > 0) {
                list[i].claimed += c;
                total += c;
            }
        }

        require(total > 0, "Nothing to claim");
        hstToken.transfer(msg.sender, total);
        emit VestedClaimed(msg.sender, total);
    }

    function totalClaimable(address user) external view returns (uint256 total) {
        VestingSchedule[] storage list = schedules[user];
        for (uint256 i = 0; i < list.length; i++) {
            total += _claimable(list[i]);
        }
    }

    function scheduleCount(address user) external view returns (uint256) {
        return schedules[user].length;
    }

    function _claimable(VestingSchedule storage s) internal view returns (uint256) {
        uint256 claimable;

        // TGE 분: 즉시 수령 가능
        uint256 tgeClaimed = s.claimed >= s.tgeAmount ? s.tgeAmount : s.claimed;
        if (s.tgeAmount > tgeClaimed) {
            claimable += s.tgeAmount - tgeClaimed;
        }

        // 선형 베스팅: 클리프 이후
        if (block.timestamp >= s.cliffEnd && s.vestingEnd > s.cliffEnd) {
            uint256 vestAmt  = s.totalAmount - s.tgeAmount;
            uint256 duration = s.vestingEnd - s.cliffEnd;
            uint256 elapsed  = block.timestamp >= s.vestingEnd ? duration : block.timestamp - s.cliffEnd;
            uint256 unlocked = (vestAmt * elapsed) / duration;
            uint256 vestClaimed = s.claimed > s.tgeAmount ? s.claimed - s.tgeAmount : 0;
            if (unlocked > vestClaimed) {
                claimable += unlocked - vestClaimed;
            }
        }

        return claimable;
    }
}
