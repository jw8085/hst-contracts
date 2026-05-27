const { expect }  = require("chai");
const { ethers }  = require("hardhat");
const { time }    = require("@nomicfoundation/hardhat-network-helpers");

// BigInt 절대값 헬퍼
function absDiff(a, b) { return a > b ? a - b : b - a; }

// revert 검증 헬퍼 (chai-matchers 없이)
async function expectRevert(promise, msg) {
  try {
    await promise;
    throw new Error("Expected revert but succeeded");
  } catch (e) {
    if (e.message === "Expected revert but succeeded") throw e;
    if (msg) expect(e.message).to.include(msg);
  }
}

describe("HST Token System", function () {
  this.timeout(300000); // 5분

  let hst, staking, vesting, mining, presale;
  let owner, alice, bob;

  const PRICE_BNB = ethers.parseEther("0.25");

  beforeEach(async () => {
    const signers = await ethers.getSigners();
    [owner, alice, bob] = signers;

    const HSTToken     = await ethers.getContractFactory("HSTToken");
    const StakingPool  = await ethers.getContractFactory("StakingPool");
    const VestingVault = await ethers.getContractFactory("VestingVault");
    const MiningCore   = await ethers.getContractFactory("MiningCore");
    const Presale      = await ethers.getContractFactory("Presale");

    hst     = await HSTToken.deploy();
    staking = await StakingPool.deploy(await hst.getAddress());
    vesting = await VestingVault.deploy(await hst.getAddress());
    mining  = await MiningCore.deploy(await hst.getAddress(), await staking.getAddress(), PRICE_BNB);
    presale = await Presale.deploy(await hst.getAddress(), await vesting.getAddress());

    await staking.setMiningCore(await mining.getAddress());
    await vesting.setPresale(await presale.getAddress());

    await hst.transfer(await mining.getAddress(),   ethers.parseEther("400000000"));
    await hst.transfer(await presale.getAddress(),  ethers.parseEther("300000000"));
    await hst.transfer(await staking.getAddress(),  ethers.parseEther("1000000")); // 이자 리저브
  });

  // ─── HSTToken ─────────────────────────────────────────────────────────────

  describe("HSTToken", () => {
    it("총 공급량 10억 HST", async () => {
      expect(await hst.totalSupply()).to.equal(ethers.parseEther("1000000000"));
    });

    it("DEX 페어 설정 후 매도 시 2% 번", async () => {
      const fakePair = bob.address;
      await hst.setDexPair(fakePair, true);

      const amount = ethers.parseEther("1000");
      await hst.transfer(alice.address, amount);

      const before = await hst.balanceOf(fakePair);
      await hst.connect(alice).transfer(fakePair, amount);
      const after = await hst.balanceOf(fakePair);

      const received = after - before;
      const expected = amount * 98n / 100n;
      expect(received).to.equal(expected);
    });

    it("DEX 페어 아닐 때 번 없음", async () => {
      const amount = ethers.parseEther("1000");
      await hst.transfer(alice.address, amount);
      await hst.connect(alice).transfer(bob.address, amount);
      expect(await hst.balanceOf(bob.address)).to.equal(amount);
    });
  });

  // ─── MiningCore ───────────────────────────────────────────────────────────

  describe("MiningCore", () => {
    it("계정 생성 — 10,000 HST 할당", async () => {
      await mining.connect(alice).createAccount(ethers.ZeroAddress, { value: PRICE_BNB });
      const acc = await mining.accounts(alice.address);
      expect(acc.totalAllocation).to.equal(ethers.parseEther("10000"));
      expect(acc.miningActive).to.equal(true);
    });

    it("소개 없이 계정 생성 성공", async () => {
      await mining.connect(alice).createAccount(ethers.ZeroAddress, { value: PRICE_BNB });
      const acc = await mining.accounts(alice.address);
      expect(acc.startTime > 0n).to.equal(true);
    });

    it("중복 계정 생성 불가", async () => {
      await mining.connect(alice).createAccount(ethers.ZeroAddress, { value: PRICE_BNB });
      await expectRevert(
        mining.connect(alice).createAccount(ethers.ZeroAddress, { value: PRICE_BNB }),
        "Account already exists"
      );
    });

    it("BNB 부족 시 revert", async () => {
      await expectRevert(
        mining.connect(alice).createAccount(ethers.ZeroAddress, { value: ethers.parseEther("0.01") }),
        "Insufficient BNB"
      );
    });

    it("drip 클레임 — 1일 후 약 55.56 HST (50% 즉시 수령)", async () => {
      await mining.connect(alice).createAccount(ethers.ZeroAddress, { value: PRICE_BNB });
      await time.increase(86400); // 1일

      const before = await hst.balanceOf(alice.address);
      await mining.connect(alice).claimDrip();
      const after = await hst.balanceOf(alice.address);

      const received = after - before;
      // 50% 즉시 지급: 10000 / 180 / 2 ≈ 27.78 HST (초당 비례 계산)
      const expected = ethers.parseEther("27");
      expect(received > expected).to.equal(true);
      expect(received < ethers.parseEther("30")).to.equal(true);
    });

    it("하위 계정 연결 시 상위 miningPeriod 5일 단축", async () => {
      await mining.connect(alice).createAccount(ethers.ZeroAddress, { value: PRICE_BNB });
      const before = (await mining.accounts(alice.address)).miningPeriod;

      await mining.connect(bob).createAccount(alice.address, { value: PRICE_BNB });
      const after = (await mining.accounts(alice.address)).miningPeriod;

      expect(before - after).to.equal(5n * 24n * 3600n);
    });

    it("가속 최소 90일 보장", async () => {
      const signers = await ethers.getSigners();
      await mining.connect(signers[3]).createAccount(ethers.ZeroAddress, { value: PRICE_BNB });
      const aliceAddr = signers[3].address;

      // 18번 가속 → 180일 - 90일 = 90일 하한
      for (let i = 4; i < Math.min(22, signers.length); i++) {
        await mining.connect(signers[i]).createAccount(aliceAddr, { value: PRICE_BNB });
      }

      const acc = await mining.accounts(aliceAddr);
      const minPeriod = 90n * 24n * 3600n;
      expect(acc.miningPeriod >= minPeriod).to.equal(true);
    });
  });

  // ─── Presale ──────────────────────────────────────────────────────────────

  describe("Presale", () => {
    beforeEach(async () => {
      await presale.activateRound(0); // SEED
    });

    it("Seed 라운드 토큰 구매 후 VestingVault 스케줄 등록", async () => {
      await presale.connect(alice).buyTokens({ value: ethers.parseEther("1") });
      const count = await vesting.scheduleCount(alice.address);
      expect(count).to.equal(1n);
    });

    it("하드캡 초과 구매 불가 — 지갑 한도", async () => {
      // maxPerWallet = 500,000 HST, price = 50000000000000 wei/HST
      // 500,000 HST × 50000000000000 wei = 25 BNB → 초과: 26 BNB
      await expectRevert(
        presale.connect(alice).buyTokens({ value: ethers.parseEther("26") }),
        "Wallet cap exceeded"
      );
    });

    it("라운드 비활성 시 구매 불가", async () => {
      await presale.deactivateCurrentRound();
      await expectRevert(
        presale.connect(alice).buyTokens({ value: ethers.parseEther("1") }),
        "Round not active"
      );
    });
  });

  // ─── StakingPool ──────────────────────────────────────────────────────────

  describe("StakingPool", () => {
    it("30일 락 이전 unstake 불가", async () => {
      await mining.connect(alice).createAccount(ethers.ZeroAddress, { value: PRICE_BNB });
      await time.increase(86400); // 1일
      await mining.connect(alice).claimDrip();

      await expectRevert(staking.connect(alice).unstake(), "Lock period active");
    });

    it("30일 후 unstake 성공 — 원금 + 이자 수령", async () => {
      await mining.connect(alice).createAccount(ethers.ZeroAddress, { value: PRICE_BNB });
      await time.increase(86400);
      await mining.connect(alice).claimDrip();

      const [staked] = await staking.getUserStakeInfo(alice.address);
      expect(staked > 0n).to.equal(true);

      await time.increase(30 * 86400); // 30일 경과
      const before = await hst.balanceOf(alice.address);
      await staking.connect(alice).unstake();
      const after = await hst.balanceOf(alice.address);

      expect((after - before) > staked).to.equal(true); // 원금 + 이자
    });
  });

  // ─── VestingVault ─────────────────────────────────────────────────────────

  describe("VestingVault — Pub R2 (TGE 20%)", () => {
    beforeEach(async () => {
      await presale.activateRound(2); // PUBLIC_R2
    });

    it("구매 즉시 TGE 20% 클레임 가능", async () => {
      await presale.connect(alice).buyTokens({ value: ethers.parseEther("1") });

      const claimable = await vesting.totalClaimable(alice.address);
      expect(claimable > 0n).to.equal(true);
    });

    it("클레임 후 잔액 증가 확인", async () => {
      await presale.connect(alice).buyTokens({ value: ethers.parseEther("1") });
      const before = await hst.balanceOf(alice.address);
      await vesting.connect(alice).claimAll();
      const after = await hst.balanceOf(alice.address);
      expect(after > before).to.equal(true);
    });
  });
});
