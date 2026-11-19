// SPDX-License-Identifier: MIT
pragma solidity ^0.8.26;

import {Test} from "forge-std/Test.sol";
import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {BasketFactory} from "../src/BasketFactory.sol";
import {BasketVault} from "../src/BasketVault.sol";
import {OracleRegistry} from "../src/OracleRegistry.sol";
import {ISwapAdapter} from "../src/interfaces/ISwapAdapter.sol";
import {MockERC20} from "../src/mocks/MockERC20.sol";
import {MockAggregator} from "../src/mocks/MockAggregator.sol";
import {MockDex} from "../src/mocks/MockDex.sol";

/// @dev A swap adapter that takes the money and delivers nothing, to prove the vault does not
///      rely on an adapter's honesty.
contract ThievingAdapter is ISwapAdapter {
    function swapExactIn(address tokenIn, address, uint256 amountIn, uint256, address, bytes calldata)
        external
        returns (uint256)
    {
        IERC20(tokenIn).transferFrom(msg.sender, address(this), amountIn);
        return type(uint256).max;
    }

    function swapExactOut(address tokenIn, address, uint256 amountOut, uint256 maxAmountIn, address, bytes calldata)
        external
        returns (uint256)
    {
        IERC20(tokenIn).transferFrom(msg.sender, address(this), maxAmountIn);
        return amountOut;
    }
}

contract BasketVaultTest is Test {
    uint256 constant USDC = 1e6;
    uint256 constant SHARE = 1e18;

    address owner = makeAddr("owner");
    address treasury = makeAddr("treasury");
    address creator = makeAddr("creator");
    address alice = makeAddr("alice");
    address bob = makeAddr("bob");

    MockERC20 usdc;
    MockERC20 nvda;
    MockERC20 aapl;
    MockERC20 tsla;
    MockAggregator nvdaFeed;
    MockAggregator aaplFeed;
    MockAggregator tslaFeed;
    OracleRegistry oracle;
    MockDex dex;
    BasketFactory factory;
    BasketVault vault;

    bytes[] noData;

    function setUp() public {
        vm.warp(1_800_000_000);

        usdc = new MockERC20("USD Coin", "USDC", 6);
        nvda = new MockERC20("NVIDIA", "NVDAc", 8);
        aapl = new MockERC20("Apple", "AAPLc", 8);
        tsla = new MockERC20("Tesla", "TSLAc", 8);
        nvdaFeed = new MockAggregator("NVDA", 150e8);
        aaplFeed = new MockAggregator("AAPL", 250e8);
        tslaFeed = new MockAggregator("TSLA", 400e8);

        oracle = new OracleRegistry(owner, address(usdc), 1 days);
        vm.startPrank(owner);
        oracle.setFeed(address(nvda), address(nvdaFeed));
        oracle.setFeed(address(aapl), address(aaplFeed));
        oracle.setFeed(address(tsla), address(tslaFeed));
        vm.stopPrank();

        // Zero-fee DEX by default so the fee maths in the tests is exact.
        dex = new MockDex(address(oracle), 0);
        // Protocol takes 10% of the performance fee; rebalances within 1% of oracle; 1 day cooldown.
        factory = new BasketFactory(owner, address(oracle), address(dex), treasury, 1_000, 100, 1 days);

        vault = _createBasket(1_000); // 50% NVDA / 50% AAPL, 10% performance fee

        usdc.mint(alice, 1_000_000 * USDC);
        usdc.mint(bob, 1_000_000 * USDC);
        vm.prank(alice);
        usdc.approve(address(vault), type(uint256).max);
        vm.prank(bob);
        usdc.approve(address(vault), type(uint256).max);
    }

    function _createBasket(uint16 feeBps) internal returns (BasketVault) {
        address[] memory tokens = new address[](2);
        tokens[0] = address(nvda);
        tokens[1] = address(aapl);
        uint256[] memory weights = new uint256[](2);
        weights[0] = 5_000;
        weights[1] = 5_000;
        vm.prank(creator);
        return BasketVault(factory.createBasket("Big Tech", "BIGT", "Two megacaps", tokens, weights, feeBps, 0));
    }

    function _setPrices(int256 nvdaPrice, int256 aaplPrice) internal {
        nvdaFeed.setPrice(nvdaPrice);
        aaplFeed.setPrice(aaplPrice);
    }

    // ------------------------------------------------------------------------------------------
    // Creation
    // ------------------------------------------------------------------------------------------

    function test_create_convertsWeightsToUnits() public view {
        // 50 USDC of NVDA at $150 = 0.33333333 NVDA; 50 USDC of AAPL at $250 = 0.2 AAPL.
        assertEq(vault.unitsPerShare(address(nvda)), 33_333_333);
        assertEq(vault.unitsPerShare(address(aapl)), 20_000_000);
        assertApproxEqAbs(vault.navPerShare(), 100 * USDC, 1);

        assertEq(vault.creator(), creator);
        assertEq(vault.performanceFeeBps(), 1_000);
        assertEq(vault.protocolFeeShareBps(), 1_000);
        assertEq(vault.description(), "Two megacaps");
        assertTrue(factory.isBasket(address(vault)));
        assertEq(factory.basketCount(), 1);
        assertEq(factory.basketsByCreator(creator)[0], address(vault));
    }

    function test_create_revertsOnBadInput() public {
        address[] memory tokens = new address[](2);
        tokens[0] = address(nvda);
        tokens[1] = address(aapl);
        uint256[] memory weights = new uint256[](2);
        weights[0] = 5_000;
        weights[1] = 4_000;

        vm.expectRevert(BasketFactory.InvalidWeights.selector);
        factory.createBasket("x", "x", "", tokens, weights, 0, 0);

        weights[1] = 5_000;
        vm.expectRevert(BasketFactory.FeeTooHigh.selector);
        factory.createBasket("x", "x", "", tokens, weights, 2_001, 0);

        tokens[1] = address(nvda);
        vm.expectRevert(abi.encodeWithSelector(BasketFactory.DuplicateToken.selector, address(nvda)));
        factory.createBasket("x", "x", "", tokens, weights, 0, 0);

        MockERC20 unknown = new MockERC20("Unknown", "UNK", 8);
        tokens[1] = address(unknown);
        vm.expectRevert(abi.encodeWithSelector(BasketFactory.UnsupportedToken.selector, address(unknown)));
        factory.createBasket("x", "x", "", tokens, weights, 0, 0);
    }

    // ------------------------------------------------------------------------------------------
    // Deposit
    // ------------------------------------------------------------------------------------------

    function test_deposit_buysExactBackingAndRefundsTheRest() public {
        uint256 before = usdc.balanceOf(alice);
        vm.prank(alice);
        uint256 spent = vault.deposit(10 * SHARE, 1_100 * USDC, alice, noData);

        // 10 shares at ~100 USDC each, on a zero-fee DEX.
        assertApproxEqAbs(spent, 1_000 * USDC, 10);
        assertEq(before - usdc.balanceOf(alice), spent, "only what was spent leaves the wallet");
        assertEq(vault.balanceOf(alice), 10 * SHARE);
        assertEq(vault.costBasis(alice), spent);
        assertEq(vault.totalCostBasis(), spent);

        // The vault holds exactly the recipe, and no stray USDC.
        assertEq(nvda.balanceOf(address(vault)), 333_333_330);
        assertEq(aapl.balanceOf(address(vault)), 200_000_000);
        assertEq(usdc.balanceOf(address(vault)), 0);
        assertEq(usdc.allowance(address(vault), address(dex)), 0);
    }

    function test_deposit_revertsWhenPriceExceedsLimit() public {
        vm.prank(alice);
        vm.expectRevert();
        vault.deposit(10 * SHARE, 999 * USDC, alice, noData);
    }

    function test_deposit_revertsIfAdapterDeliversNothing() public {
        ThievingAdapter thief = new ThievingAdapter();
        vm.prank(owner);
        factory.setSwapAdapter(address(thief));

        vm.prank(alice);
        vm.expectRevert(abi.encodeWithSelector(BasketVault.ShortDelivery.selector, address(nvda)));
        vault.deposit(10 * SHARE, 1_100 * USDC, alice, noData);
    }

    // ------------------------------------------------------------------------------------------
    // Redeem and the profit-share fee
    // ------------------------------------------------------------------------------------------

    function test_redeem_atProfit_chargesFeeOnProfitOnly() public {
        vm.prank(alice);
        uint256 spent = vault.deposit(10 * SHARE, 1_100 * USDC, alice, noData);

        // Both stocks rise 20%: the position is worth ~1,200 USDC.
        _setPrices(180e8, 300e8);

        uint256 before = usdc.balanceOf(alice);
        vm.prank(alice);
        (uint256 out, uint256 fee) = vault.redeem(10 * SHARE, 0, alice, noData);

        uint256 gross = out + fee;
        assertApproxEqAbs(gross, 1_200 * USDC, 10);
        // Fee is 10% of the profit, not 10% of the proceeds.
        assertEq(fee, (gross - spent) * 1_000 / 10_000);
        assertApproxEqAbs(fee, 20 * USDC, 10);
        assertEq(usdc.balanceOf(alice) - before, out);

        // 10% of the fee to the protocol, the rest to the creator.
        uint256 protocolFee = fee * 1_000 / 10_000;
        assertEq(vault.accruedProtocolFees(address(usdc)), protocolFee);
        assertEq(vault.accruedCreatorFees(address(usdc)), fee - protocolFee);
        assertEq(vault.lifetimeCreatorFees(), fee - protocolFee);

        assertEq(vault.totalSupply(), 0);
        assertEq(vault.costBasis(alice), 0);
        assertEq(vault.totalCostBasis(), 0);
    }

    function test_redeem_atLoss_chargesNothing() public {
        vm.prank(alice);
        vault.deposit(10 * SHARE, 1_100 * USDC, alice, noData);

        _setPrices(120e8, 200e8); // both down 20%

        vm.prank(alice);
        (uint256 out, uint256 fee) = vault.redeem(10 * SHARE, 0, alice, noData);
        assertEq(fee, 0);
        assertApproxEqAbs(out, 800 * USDC, 10);
        assertEq(vault.accruedCreatorFees(address(usdc)), 0);
    }

    function test_redeem_partial_usesProRataCostBasis() public {
        vm.prank(alice);
        uint256 spent = vault.deposit(10 * SHARE, 1_100 * USDC, alice, noData);
        _setPrices(180e8, 300e8);

        vm.prank(alice);
        (, uint256 fee) = vault.redeem(4 * SHARE, 0, alice, noData);

        // 40% of the shares carry 40% of the basis; profit on them is ~80 USDC, fee ~8.
        assertApproxEqAbs(fee, 8 * USDC, 10);
        assertEq(vault.costBasis(alice), spent - spent * 4 / 10);
        assertEq(vault.balanceOf(alice), 6 * SHARE);
    }

    function test_redeem_averagesCostBasisAcrossDeposits() public {
        vm.prank(alice);
        uint256 first = vault.deposit(10 * SHARE, 1_100 * USDC, alice, noData);
        _setPrices(300e8, 500e8); // doubles
        vm.prank(alice);
        uint256 second = vault.deposit(10 * SHARE, 2_100 * USDC, alice, noData);

        assertApproxEqAbs(second, 2_000 * USDC, 10);
        assertEq(vault.costBasis(alice), first + second);

        // Selling everything at the doubled price realises ~1,000 of profit (only the first lot gained).
        vm.prank(alice);
        (, uint256 fee) = vault.redeem(20 * SHARE, 0, alice, noData);
        assertApproxEqAbs(fee, 100 * USDC, 10);
    }

    function test_redeem_revertsBelowMinimum() public {
        vm.prank(alice);
        vault.deposit(10 * SHARE, 1_100 * USDC, alice, noData);
        vm.prank(alice);
        vm.expectRevert();
        vault.redeem(10 * SHARE, 1_001 * USDC, alice, noData);
    }

    function test_zeroFeeBasket_neverChargesFees() public {
        BasketVault free = _createBasket(0);
        vm.startPrank(alice);
        usdc.approve(address(free), type(uint256).max);
        free.deposit(10 * SHARE, 1_100 * USDC, alice, noData);
        vm.stopPrank();
        _setPrices(300e8, 500e8);
        vm.prank(alice);
        (, uint256 fee) = free.redeem(10 * SHARE, 0, alice, noData);
        assertEq(fee, 0);
    }

    function test_dexFeesReduceProfitBeforeTheCreatorIsPaid() public {
        dex.setFee(30); // 0.30% each way
        vm.prank(alice);
        uint256 spent = vault.deposit(10 * SHARE, 1_100 * USDC, alice, noData);
        assertGt(spent, 1_000 * USDC, "entry cost includes the DEX fee");

        // Flat market: the round trip loses money to the DEX, so there is no profit and no fee.
        vm.prank(alice);
        (uint256 out, uint256 fee) = vault.redeem(10 * SHARE, 0, alice, noData);
        assertEq(fee, 0);
        assertLt(out, spent);
    }

    // ------------------------------------------------------------------------------------------
    // Cost basis follows transfers
    // ------------------------------------------------------------------------------------------

    function test_transfer_movesCostBasisSoTheFeeCannotBeDodged() public {
        vm.prank(alice);
        uint256 spent = vault.deposit(10 * SHARE, 1_100 * USDC, alice, noData);
        _setPrices(180e8, 300e8);

        vm.prank(alice);
        vault.transfer(bob, 4 * SHARE);

        uint256 moved = spent * 4 / 10;
        assertEq(vault.costBasis(bob), moved);
        assertEq(vault.costBasis(alice), spent - moved);
        assertEq(vault.totalCostBasis(), spent);

        // Bob inherits Alice's low basis and pays the fee on the gain when he exits.
        vm.prank(bob);
        (, uint256 fee) = vault.redeem(4 * SHARE, 0, bob, noData);
        assertApproxEqAbs(fee, 8 * USDC, 10);
    }

    function test_transferFrom_andSelfTransfer_keepBasisConsistent() public {
        vm.prank(alice);
        uint256 spent = vault.deposit(10 * SHARE, 1_100 * USDC, alice, noData);

        vm.prank(alice);
        vault.transfer(alice, 5 * SHARE);
        assertEq(vault.costBasis(alice), spent);

        vm.prank(alice);
        vault.approve(bob, 10 * SHARE);
        vm.prank(bob);
        vault.transferFrom(alice, bob, 10 * SHARE);
        assertEq(vault.costBasis(alice), 0);
        assertEq(vault.costBasis(bob), spent);
    }

    // ------------------------------------------------------------------------------------------
    // In-kind redemption
    // ------------------------------------------------------------------------------------------

    function test_redeemInKind_deliversTokensAndWithholdsFeeInKind() public {
        vm.prank(alice);
        uint256 spent = vault.deposit(10 * SHARE, 1_100 * USDC, alice, noData);
        _setPrices(180e8, 300e8);

        // Even with the swap venue completely broken, the in-kind exit works.
        ThievingAdapter broken = new ThievingAdapter();
        vm.prank(owner);
        factory.setSwapAdapter(address(broken));

        vm.prank(alice);
        (address[] memory tokens, uint256[] memory amounts) = vault.redeemInKind(10 * SHARE, alice);
        assertEq(tokens.length, 2);

        // Value ~1,200, profit ~200, fee ~20 => 1/60th of every token is withheld.
        uint256 value = 1_200 * USDC;
        uint256 fee = (value - spent) / 10;
        uint256 nvdaWithheld = 333_333_330 * fee / value;
        assertApproxEqAbs(amounts[0], 333_333_330 - nvdaWithheld, 5);
        assertEq(nvda.balanceOf(alice), amounts[0]);
        assertEq(aapl.balanceOf(alice), amounts[1]);

        uint256 creatorNvda = vault.accruedCreatorFees(address(nvda));
        uint256 protocolNvda = vault.accruedProtocolFees(address(nvda));
        assertApproxEqAbs(creatorNvda + protocolNvda, nvdaWithheld, 5);
        assertApproxEqAbs(protocolNvda, nvdaWithheld / 10, 5);

        // Fees are claimable in kind.
        address[] memory claim = new address[](2);
        claim[0] = address(nvda);
        claim[1] = address(aapl);
        vault.claimCreatorFees(claim);
        vault.claimProtocolFees(claim);
        assertEq(nvda.balanceOf(creator), creatorNvda);
        assertEq(nvda.balanceOf(treasury), protocolNvda);
        assertEq(nvda.balanceOf(address(vault)), 0);
        assertEq(aapl.balanceOf(address(vault)), 0);
    }

    // ------------------------------------------------------------------------------------------
    // Fee claims
    // ------------------------------------------------------------------------------------------

    function test_claimFees_paysCreatorAndTreasury_andLeavesBackingUntouched() public {
        vm.prank(alice);
        vault.deposit(10 * SHARE, 1_100 * USDC, alice, noData);
        vm.prank(bob);
        vault.deposit(5 * SHARE, 600 * USDC, bob, noData);
        _setPrices(180e8, 300e8);
        vm.prank(alice);
        (, uint256 fee) = vault.redeem(10 * SHARE, 0, alice, noData);

        address[] memory claim = new address[](1);
        claim[0] = address(usdc);
        vm.prank(bob); // anyone can trigger the payout; it still goes to the creator
        vault.claimCreatorFees(claim);
        vault.claimProtocolFees(claim);

        uint256 protocolFee = fee / 10;
        assertEq(usdc.balanceOf(creator), fee - protocolFee);
        assertEq(usdc.balanceOf(treasury), protocolFee);
        assertEq(vault.accruedCreatorFees(address(usdc)), 0);

        // Bob's backing is intact.
        assertEq(nvda.balanceOf(address(vault)), 166_666_665);
        assertEq(aapl.balanceOf(address(vault)), 100_000_000);
    }

    function test_creatorRole_twoStepTransfer() public {
        vm.prank(alice);
        vm.expectRevert(BasketVault.NotCreator.selector);
        vault.transferCreator(alice);

        vm.prank(creator);
        vault.transferCreator(bob);
        assertEq(vault.creator(), creator);

        vm.prank(alice);
        vm.expectRevert(BasketVault.NotPendingCreator.selector);
        vault.acceptCreator();

        vm.prank(bob);
        vault.acceptCreator();
        assertEq(vault.creator(), bob);
    }

    // ------------------------------------------------------------------------------------------
    // Rebalancing
    // ------------------------------------------------------------------------------------------

    function _swapNvdaForTsla() internal view returns (BasketVault.Trade[] memory trades) {
        // Sell all NVDA for USDC, then spend all of that USDC on TSLA.
        trades = new BasketVault.Trade[](2);
        trades[0] = BasketVault.Trade(address(nvda), address(usdc), type(uint256).max, 0, "");
        trades[1] = BasketVault.Trade(address(usdc), address(tsla), type(uint256).max, 0, "");
    }

    function test_rebalance_replacesAConstituent() public {
        vm.prank(alice);
        vault.deposit(10 * SHARE, 1_100 * USDC, alice, noData);
        uint256 navBefore = vault.navPerShare();

        vm.prank(creator);
        vault.rebalance(_swapNvdaForTsla());

        address[] memory tokens = vault.getTokens();
        assertEq(tokens.length, 2);
        assertEq(tokens[0], address(aapl));
        assertEq(tokens[1], address(tsla));
        assertFalse(vault.isConstituent(address(nvda)));
        assertFalse(vault.isConstituent(address(usdc)));
        assertEq(vault.unitsPerShare(address(nvda)), 0);
        // 50 USDC of TSLA at $400 = 0.125 TSLA per share.
        assertApproxEqAbs(vault.unitsPerShare(address(tsla)), 12_500_000, 2);
        assertApproxEqAbs(vault.navPerShare(), navBefore, 5);
        assertEq(vault.rebalanceCount(), 1);

        // Investors can still exit, and the creator took nothing.
        vm.prank(alice);
        (uint256 out,) = vault.redeem(10 * SHARE, 0, alice, noData);
        assertApproxEqAbs(out, 1_000 * USDC, 100); // within 0.0001 USDC: 8-decimal rounding dust
        assertEq(usdc.balanceOf(creator), 0);
    }

    function test_rebalance_onlyCreator() public {
        vm.prank(alice);
        vault.deposit(10 * SHARE, 1_100 * USDC, alice, noData);
        BasketVault.Trade[] memory trades = _swapNvdaForTsla();
        vm.prank(alice);
        vm.expectRevert(BasketVault.NotCreator.selector);
        vault.rebalance(trades);
    }

    function test_rebalance_enforcesCooldown() public {
        vm.prank(alice);
        vault.deposit(10 * SHARE, 1_100 * USDC, alice, noData);
        vm.prank(creator);
        vault.rebalance(_swapNvdaForTsla());

        BasketVault.Trade[] memory back = new BasketVault.Trade[](1);
        back[0] = BasketVault.Trade(address(tsla), address(nvda), type(uint256).max, 0, "");
        vm.prank(creator);
        vm.expectRevert(abi.encodeWithSelector(BasketVault.CooldownActive.selector, block.timestamp + 1 days));
        vault.rebalance(back);

        vm.warp(block.timestamp + 1 days);
        nvdaFeed.touch();
        tslaFeed.touch();
        vm.prank(creator);
        vault.rebalance(back);
        assertTrue(vault.isConstituent(address(nvda)));
    }

    function test_rebalance_revertsOnStalePrices() public {
        vm.prank(alice);
        vault.deposit(10 * SHARE, 1_100 * USDC, alice, noData);

        // A weekend passes without feed updates: rebalancing is blocked...
        vm.warp(block.timestamp + 2 days);
        BasketVault.Trade[] memory trades = _swapNvdaForTsla();
        vm.prank(creator);
        vm.expectRevert();
        vault.rebalance(trades);

        // ...but investors can still get in and out, because cash flows never read the oracle.
        vm.prank(bob);
        vault.deposit(1 * SHARE, 110 * USDC, bob, noData);
        vm.prank(alice);
        vault.redeem(10 * SHARE, 0, alice, noData);
    }

    function test_rebalance_revertsWhenTradeIsWorseThanOracleBound() public {
        vm.prank(alice);
        vault.deposit(10 * SHARE, 1_100 * USDC, alice, noData);

        dex.setFee(150); // 1.5% execution cost vs a 1% bound
        BasketVault.Trade[] memory trades = _swapNvdaForTsla();
        vm.prank(creator);
        vm.expectRevert();
        vault.rebalance(trades);

        dex.setFee(50); // 0.5% is inside the bound
        vm.prank(creator);
        vault.rebalance(trades);
    }

    function test_rebalance_revertsForUnsupportedOrNonConstituentTokens() public {
        vm.prank(alice);
        vault.deposit(10 * SHARE, 1_100 * USDC, alice, noData);

        MockERC20 scam = new MockERC20("Scam", "SCAM", 8);
        BasketVault.Trade[] memory trades = new BasketVault.Trade[](1);
        trades[0] = BasketVault.Trade(address(nvda), address(scam), 1e8, 0, "");
        vm.prank(creator);
        vm.expectRevert(abi.encodeWithSelector(BasketVault.UnsupportedToken.selector, address(scam)));
        vault.rebalance(trades);

        trades[0] = BasketVault.Trade(address(tsla), address(nvda), 1e8, 0, "");
        vm.prank(creator);
        vm.expectRevert(abi.encodeWithSelector(BasketVault.NotConstituent.selector, address(tsla)));
        vault.rebalance(trades);
    }

    function test_rebalance_cannotSpendAccruedFees() public {
        // Hold USDC as a constituent so that fee USDC and backing USDC sit side by side.
        vm.prank(alice);
        vault.deposit(10 * SHARE, 1_100 * USDC, alice, noData);
        vm.prank(bob);
        vault.deposit(10 * SHARE, 1_100 * USDC, bob, noData);
        _setPrices(180e8, 300e8);
        vm.prank(alice);
        (, uint256 fee) = vault.redeem(10 * SHARE, 0, alice, noData);
        assertGt(fee, 0);

        BasketVault.Trade[] memory trades = new BasketVault.Trade[](1);
        trades[0] = BasketVault.Trade(address(nvda), address(usdc), type(uint256).max, 0, "");
        vm.prank(creator);
        vault.rebalance(trades);

        // Units of the USDC sleeve are computed from backing only: fees stay claimable in full.
        uint256 usdcBacking = vault.unitsPerShare(address(usdc)) * 10;
        assertLe(usdcBacking + fee, usdc.balanceOf(address(vault)));

        address[] memory claim = new address[](1);
        claim[0] = address(usdc);
        vault.claimCreatorFees(claim);
        vault.claimProtocolFees(claim);
        vm.prank(bob);
        vault.redeem(10 * SHARE, 0, bob, noData); // still fully redeemable
    }

    // ------------------------------------------------------------------------------------------
    // Cash sleeve
    // ------------------------------------------------------------------------------------------

    function test_basketWithCashSleeve() public {
        address[] memory tokens = new address[](2);
        tokens[0] = address(usdc);
        tokens[1] = address(tsla);
        uint256[] memory weights = new uint256[](2);
        weights[0] = 2_000;
        weights[1] = 8_000;
        vm.prank(creator);
        BasketVault v = BasketVault(factory.createBasket("Tesla + cash", "TSLACASH", "", tokens, weights, 1_000, 0));
        assertEq(v.unitsPerShare(address(usdc)), 20 * USDC);

        vm.startPrank(alice);
        usdc.approve(address(v), type(uint256).max);
        uint256 spent = v.deposit(10 * SHARE, 1_100 * USDC, alice, noData);
        assertApproxEqAbs(spent, 1_000 * USDC, 10);
        assertEq(usdc.balanceOf(address(v)), 200 * USDC);

        tslaFeed.setPrice(500e8); // +25% on the 80% sleeve => +20% overall
        (uint256 out, uint256 fee) = v.redeem(10 * SHARE, 0, alice, noData);
        vm.stopPrank();
        assertApproxEqAbs(out + fee, 1_200 * USDC, 10);
        assertApproxEqAbs(fee, 20 * USDC, 10);
        assertEq(usdc.balanceOf(address(v)), fee);
    }

    // ------------------------------------------------------------------------------------------
    // Views
    // ------------------------------------------------------------------------------------------

    function test_views_positionAndComposition() public {
        vm.prank(alice);
        uint256 spent = vault.deposit(10 * SHARE, 1_100 * USDC, alice, noData);
        _setPrices(180e8, 300e8);

        (uint256 shares, uint256 basis, uint256 value, uint256 feeIfExited) = vault.positionOf(alice);
        assertEq(shares, 10 * SHARE);
        assertEq(basis, spent);
        assertApproxEqAbs(value, 1_200 * USDC, 10);
        assertApproxEqAbs(feeIfExited, 20 * USDC, 10);
        assertApproxEqAbs(vault.totalValue(), 1_200 * USDC, 10);

        (address[] memory tokens, uint256[] memory units, uint256[] memory balances, uint256[] memory values) =
            vault.getComposition();
        assertEq(tokens.length, 2);
        assertEq(units[0], 33_333_333);
        assertEq(balances[0], 333_333_330);
        assertApproxEqAbs(values[0] + values[1], 1_200 * USDC, 10);

        (, uint256[] memory amounts, uint256 estimate) = vault.quoteDeposit(1 * SHARE);
        assertEq(amounts[0], 33_333_333);
        assertApproxEqAbs(estimate, 120 * USDC, 2);
    }

    // ------------------------------------------------------------------------------------------
    // Fuzz: solvency and fee bounds
    // ------------------------------------------------------------------------------------------

    /// @dev Whatever mix of deposits, price moves and redemptions happens, every outstanding
    ///      share stays fully backed and the fee never exceeds the configured share of profit.
    function testFuzz_solvencyAndFeeBound(
        uint96 aliceShares,
        uint96 bobShares,
        uint16 aliceRedeemBps,
        uint32 nvdaPrice,
        uint32 aaplPrice,
        uint8 dexFee
    ) public {
        uint256 a = bound(aliceShares, 1e12, 1_000 * SHARE);
        uint256 b = bound(bobShares, 1e12, 1_000 * SHARE);
        dex.setFee(uint16(bound(dexFee, 0, 100)));

        vm.prank(alice);
        uint256 aliceSpent = vault.deposit(a, 500_000 * USDC, alice, noData);
        _assertBacked();

        _setPrices(int256(bound(nvdaPrice, 1e8, 2_000e8)), int256(bound(aaplPrice, 1e8, 2_000e8)));
        usdc.mint(bob, 100_000_000 * USDC);
        vm.prank(bob);
        vault.deposit(b, 50_000_000 * USDC, bob, noData);
        _assertBacked();

        uint256 redeemShares = a * bound(aliceRedeemBps, 1, 10_000) / 10_000;
        if (redeemShares == 0) redeemShares = 1;
        uint256 basisBefore = vault.costBasis(alice);
        vm.prank(alice);
        (uint256 out, uint256 fee) = vault.redeem(redeemShares, 0, alice, noData);
        _assertBacked();

        uint256 basisUsed = basisBefore - vault.costBasis(alice);
        uint256 gross = out + fee;
        if (gross > basisUsed) {
            assertLe(fee, (gross - basisUsed) * 1_000 / 10_000);
        } else {
            assertEq(fee, 0);
        }
        assertLe(basisUsed, aliceSpent);
        assertEq(vault.totalCostBasis(), vault.costBasis(alice) + vault.costBasis(bob));
        assertEq(
            usdc.balanceOf(address(vault)),
            vault.accruedCreatorFees(address(usdc)) + vault.accruedProtocolFees(address(usdc))
        );
    }

    function _assertBacked() internal view {
        address[] memory tokens = vault.getTokens();
        uint256 supply = vault.totalSupply();
        for (uint256 i; i < tokens.length; ++i) {
            uint256 owed = vault.unitsPerShare(tokens[i]) * supply / SHARE;
            assertGe(IERC20(tokens[i]).balanceOf(address(vault)), owed, "share backing");
        }
    }

    // ------------------------------------------------------------------------------------------
    // Holding fee (annual, creator-set)
    // ------------------------------------------------------------------------------------------

    function _createWithHoldingFee(uint16 profitBps, uint16 holdingBps) internal returns (BasketVault v) {
        address[] memory tokens = new address[](2);
        tokens[0] = address(nvda);
        tokens[1] = address(aapl);
        uint256[] memory weights = new uint256[](2);
        weights[0] = 5_000;
        weights[1] = 5_000;
        vm.prank(creator);
        v = BasketVault(factory.createBasket("Fund", "FUND", "", tokens, weights, profitBps, holdingBps));
        vm.prank(alice);
        usdc.approve(address(v), type(uint256).max);
        vm.prank(bob);
        usdc.approve(address(v), type(uint256).max);
    }

    function _assertFreeBacked(BasketVault v) internal view {
        address[] memory tokens = v.getTokens();
        uint256 supply = v.totalSupply();
        for (uint256 i; i < tokens.length; ++i) {
            uint256 free = IERC20(tokens[i]).balanceOf(address(v)) - v.accruedCreatorFees(tokens[i])
                - v.accruedProtocolFees(tokens[i]);
            assertGe(free, v.unitsPerShare(tokens[i]) * supply / SHARE, "free backing");
        }
    }

    function test_holdingFee_takesTheAnnualRateFromHoldings() public {
        BasketVault v = _createWithHoldingFee(0, 200); // 2% a year, no profit share
        vm.prank(alice);
        v.deposit(100 * SHARE, 10_100 * USDC, alice, noData);
        uint256 nvdaUnits = v.unitsPerShare(address(nvda));
        uint256 nvdaBacking = IERC20(address(nvda)).balanceOf(address(v));

        vm.warp(block.timestamp + 365 days);
        (uint16 rate,,, uint256 owed) = v.managementFeeInfo();
        assertEq(rate, 200);
        assertEq(owed, 0.02e18);
        v.accrueManagementFee();

        // 2% of every holding left the backing; the protocol keeps 10% of it.
        uint256 fee = v.accruedCreatorFees(address(nvda)) + v.accruedProtocolFees(address(nvda));
        assertApproxEqAbs(fee, nvdaBacking * 2 / 100, 1);
        assertApproxEqAbs(v.accruedProtocolFees(address(nvda)), fee / 10, 1);
        assertApproxEqAbs(v.unitsPerShare(address(nvda)), nvdaUnits * 98 / 100, 1);
        assertApproxEqRel(v.navPerShare(), 98 * USDC, 1e14);
        assertApproxEqRel(v.lifetimeCreatorFees() + v.lifetimeProtocolFees(), 200 * USDC, 1e14);
        _assertFreeBacked(v);

        // Alice leaves with 98% of her money; with no profit share nothing else is taken.
        vm.prank(alice);
        (uint256 out, uint256 perfFee) = v.redeem(100 * SHARE, 0, alice, noData);
        assertEq(perfFee, 0);
        assertApproxEqRel(out, 9_800 * USDC, 1e14);

        // The creator's in-kind fees are claimable and the vault stays solvent.
        address[] memory toClaim = v.getTokens();
        v.claimCreatorFees(toClaim);
        assertGt(IERC20(address(nvda)).balanceOf(creator), 0);
        assertGt(IERC20(address(aapl)).balanceOf(creator), 0);
    }

    function test_holdingFee_newInvestorDoesNotPayForThePast() public {
        BasketVault v = _createWithHoldingFee(0, 200);
        vm.prank(alice);
        v.deposit(100 * SHARE, 10_100 * USDC, alice, noData);
        vm.warp(block.timestamp + 365 days);

        // Bob's deposit first charges the year Alice was in, then prices his shares.
        vm.prank(bob);
        uint256 paid = v.deposit(100 * SHARE, 10_100 * USDC, bob, noData);
        assertApproxEqRel(paid, 9_800 * USDC, 1e14);
        (,, uint256 aliceValue,) = v.positionOf(alice);
        (,, uint256 bobValue,) = v.positionOf(bob);
        assertApproxEqRel(aliceValue, 9_800 * USDC, 1e14);
        assertApproxEqRel(bobValue, paid, 1e14);
        _assertFreeBacked(v);
    }

    function test_holdingFee_notChargedWhileEmpty() public {
        BasketVault v = _createWithHoldingFee(0, 200);
        vm.warp(block.timestamp + 365 days);
        vm.prank(alice);
        uint256 paid = v.deposit(10 * SHARE, 1_010 * USDC, alice, noData);
        assertApproxEqAbs(paid, 1_000 * USDC, 1);
        assertEq(v.accruedCreatorFees(address(nvda)), 0);
    }

    function test_holdingFee_chargedAtMostHourly() public {
        BasketVault v = _createWithHoldingFee(0, 200);
        vm.prank(alice);
        v.deposit(100 * SHARE, 10_100 * USDC, alice, noData);
        uint256 units = v.unitsPerShare(address(nvda));
        // Read the clock from the vault: with via_ir a bare block.timestamp can be re-read after a warp.
        uint256 t0 = v.lastFeeAccrual();

        vm.warp(t0 + 30 minutes);
        v.accrueManagementFee();
        assertEq(v.unitsPerShare(address(nvda)), units);
        assertEq(v.accruedCreatorFees(address(nvda)), 0);

        // The skipped half hour is not lost: it is charged with the next one.
        vm.warp(t0 + 1 hours);
        v.accrueManagementFee();
        uint256 expected = IERC20(address(nvda)).balanceOf(address(v)) * 200 / 10_000 / (365 * 24);
        uint256 fee = v.accruedCreatorFees(address(nvda)) + v.accruedProtocolFees(address(nvda));
        assertApproxEqRel(fee, expected, 1e15);
    }

    function test_holdingFee_cutIsImmediate_riseWaitsForNotice() public {
        BasketVault v = _createWithHoldingFee(0, 100);
        vm.prank(alice);
        v.deposit(100 * SHARE, 10_100 * USDC, alice, noData);

        // Cut: in force at once.
        vm.prank(creator);
        v.setManagementFee(50);
        assertEq(v.managementFeeBps(), 50);

        // Rise: announced, not yet in force.
        uint256 announcedAt = block.timestamp;
        vm.prank(creator);
        v.setManagementFee(200);
        (uint16 rate, uint16 pending, uint64 at,) = v.managementFeeInfo();
        assertEq(rate, 50);
        assertEq(pending, 200);
        assertEq(at, announcedAt + 7 days);

        // A year later: 7 days at 0.5%, then 358 days at 2%.
        vm.warp(announcedAt + 365 days);
        (rate, pending, at,) = v.managementFeeInfo();
        assertEq(rate, 200);
        assertEq(pending, 0);
        uint256 nvdaBefore = IERC20(address(nvda)).balanceOf(address(v));
        v.accrueManagementFee();
        assertEq(v.managementFeeBps(), 200);
        assertEq(v.pendingManagementFeeAt(), 0);
        uint256 expected = nvdaBefore * (50 * 7 days + 200 * 358 days) / (10_000 * 365 days);
        uint256 fee = v.accruedCreatorFees(address(nvda)) + v.accruedProtocolFees(address(nvda));
        assertApproxEqAbs(fee, expected, 2);

        // A cut while a rise is waiting cancels the rise.
        vm.prank(creator);
        v.setManagementFee(200);
        vm.prank(creator);
        v.setManagementFee(150);
        assertEq(v.managementFeeBps(), 150);
        assertEq(v.pendingManagementFeeBps(), 0);
    }

    function test_holdingFee_onlyCreator_andCapped() public {
        BasketVault v = _createWithHoldingFee(0, 100);
        vm.prank(alice);
        vm.expectRevert(BasketVault.NotCreator.selector);
        v.setManagementFee(50);

        vm.prank(creator);
        vm.expectRevert(BasketVault.FeeTooHigh.selector);
        v.setManagementFee(201);

        address[] memory tokens = new address[](1);
        tokens[0] = address(nvda);
        uint256[] memory weights = new uint256[](1);
        weights[0] = 10_000;
        vm.expectRevert(BasketVault.FeeTooHigh.selector);
        factory.createBasket("x", "x", "", tokens, weights, 0, 201);
    }

    function test_holdingFee_andProfitShareTogether_profitIsMeasuredAfterTheHoldingFee() public {
        BasketVault v = _createWithHoldingFee(1_000, 200); // 10% of profit + 2% a year
        vm.prank(alice);
        v.deposit(100 * SHARE, 10_100 * USDC, alice, noData);
        vm.warp(block.timestamp + 365 days);
        _setPrices(165e8, 275e8); // +10%
        // Value after a year: 10,000 * 1.10 * 0.98 = 10,780. Profit 780, profit share 78.
        vm.prank(alice);
        (uint256 out, uint256 perfFee) = v.redeem(100 * SHARE, 0, alice, noData);
        assertApproxEqRel(perfFee, 78 * USDC, 1e13);
        assertApproxEqRel(out, 10_702 * USDC, 1e13);
    }

    function testFuzz_holdingFee_keepsTheVaultSolvent(uint16 bps, uint32 gap1, uint32 gap2, uint96 shares) public {
        bps = uint16(bound(bps, 0, 200));
        shares = uint96(bound(shares, 1e15, 1_000 * SHARE));
        BasketVault v = _createWithHoldingFee(1_000, bps);
        uint256 t0 = v.lastFeeAccrual(); // see test_holdingFee_chargedAtMostHourly
        uint256 t1 = t0 + bound(gap1, 0, 3 * 365 days);
        vm.prank(alice);
        v.deposit(shares, 200_000 * USDC, alice, noData);
        vm.warp(t1);
        vm.prank(bob);
        v.deposit(shares, 200_000 * USDC, bob, noData);
        _assertFreeBacked(v);
        vm.warp(t1 + bound(gap2, 0, 3 * 365 days));
        vm.prank(alice);
        v.redeem(shares, 0, alice, noData);
        vm.prank(bob);
        v.redeem(shares, 0, bob, noData);
        address[] memory toClaim = v.getTokens();
        v.claimCreatorFees(toClaim);
        v.claimProtocolFees(toClaim);
        assertEq(v.totalSupply(), 0);
    }
}
