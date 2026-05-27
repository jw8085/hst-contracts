const { ethers } = require("hardhat");

/**
 * HST 전체 배포 스크립트
 *
 * 배포 순서:
 *  1. HSTToken
 *  2. StakingPool (HSTToken 주소 필요)
 *  3. VestingVault (HSTToken 주소 필요)
 *  4. MiningCore (HSTToken + StakingPool 주소 필요)
 *  5. Presale (HSTToken + VestingVault 주소 필요)
 *  6. 권한 연결 (setMiningCore, setPresale)
 *  7. 리저브 토큰 분배
 */
async function main() {
  const [deployer] = await ethers.getSigners();
  console.log("배포 계정:", deployer.address);
  console.log("잔액:", ethers.formatEther(await ethers.provider.getBalance(deployer.address)), "BNB\n");

  // ── 1. HSTToken ──────────────────────────────────────────────────────────
  console.log("1/5 HSTToken 배포 중...");
  const HSTToken = await ethers.getContractFactory("HSTToken");
  const hst = await HSTToken.deploy();
  await hst.waitForDeployment();
  console.log("   HSTToken:", await hst.getAddress());

  // ── 2. StakingPool ───────────────────────────────────────────────────────
  console.log("2/5 StakingPool 배포 중...");
  const StakingPool = await ethers.getContractFactory("StakingPool");
  const staking = await StakingPool.deploy(await hst.getAddress());
  await staking.waitForDeployment();
  console.log("   StakingPool:", await staking.getAddress());

  // ── 3. VestingVault ──────────────────────────────────────────────────────
  console.log("3/5 VestingVault 배포 중...");
  const VestingVault = await ethers.getContractFactory("VestingVault");
  const vesting = await VestingVault.deploy(await hst.getAddress());
  await vesting.waitForDeployment();
  console.log("   VestingVault:", await vesting.getAddress());

  // ── 4. MiningCore ────────────────────────────────────────────────────────
  console.log("4/5 MiningCore 배포 중...");
  // accountPriceBNB: 5,000 HST @ $0.03 / BNB=$600 → 0.25 BNB = 250000000000000000
  const accountPriceBNB = process.env.ACCOUNT_PRICE_BNB || "250000000000000000";
  const MiningCore = await ethers.getContractFactory("MiningCore");
  const mining = await MiningCore.deploy(
    await hst.getAddress(),
    await staking.getAddress(),
    accountPriceBNB
  );
  await mining.waitForDeployment();
  console.log("   MiningCore:", await mining.getAddress());

  // ── 5. Presale ───────────────────────────────────────────────────────────
  console.log("5/5 Presale 배포 중...");
  const Presale = await ethers.getContractFactory("Presale");
  const presale = await Presale.deploy(
    await hst.getAddress(),
    await vesting.getAddress()
  );
  await presale.waitForDeployment();
  console.log("   Presale:", await presale.getAddress());

  // ── 6. 권한 연결 ─────────────────────────────────────────────────────────
  console.log("\n권한 연결 중...");
  await staking.setMiningCore(await mining.getAddress());
  console.log("   StakingPool.miningCore =", await mining.getAddress());

  await vesting.setPresale(await presale.getAddress());
  console.log("   VestingVault.presale   =", await presale.getAddress());

  // ── 7. 토큰 배분 ─────────────────────────────────────────────────────────
  console.log("\n토큰 배분 중...");

  const MINING_RESERVE  = ethers.parseEther("400000000"); // 40% — 채굴 리저브
  const PRESALE_SUPPLY  = ethers.parseEther("300000000"); // 30% — 프리세일
  const ECOSYSTEM       = ethers.parseEther("100000000"); // 10% — 생태계/마케팅
  const LP_SUPPLY       = ethers.parseEther("50000000");  //  5% — 유동성

  await hst.transfer(await mining.getAddress(), MINING_RESERVE);
  console.log("   MiningCore ← 400,000,000 HST (채굴 리저브)");

  await hst.transfer(await presale.getAddress(), PRESALE_SUPPLY);
  console.log("   Presale    ← 300,000,000 HST (프리세일)");

  // 나머지 팀(15%) + 생태계(10%) + LP(5%) = 250M은 deployer 보관 (별도 베스팅 설정)
  console.log("   Deployer   ← 250,000,000 HST (팀 15% + 생태계 10% + LP 5%)");

  // ── 결과 출력 ─────────────────────────────────────────────────────────────
  console.log("\n========================================");
  console.log("배포 완료!");
  console.log("========================================");
  console.log("HSTToken    :", await hst.getAddress());
  console.log("StakingPool :", await staking.getAddress());
  console.log("VestingVault:", await vesting.getAddress());
  console.log("MiningCore  :", await mining.getAddress());
  console.log("Presale     :", await presale.getAddress());
  console.log("========================================");
  console.log("\n다음 단계:");
  console.log("1. BSCScan에서 각 컨트랙트 verify: npx hardhat verify --network bscTestnet <address>");
  console.log("2. HSTToken.setDexPair(PancakeSwap LP 주소, true)");
  console.log("3. Presale.activateRound(0) — Seed 라운드 시작");
}

main().catch((err) => {
  console.error(err);
  process.exit(1);
});
