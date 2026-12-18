// SPDX-License-Identifier: MIT
pragma solidity ^0.8.28;

import {Test} from "forge-std/Test.sol";
import {ERC20} from "@openzeppelin/contracts/token/ERC20/ERC20.sol";
import {StaxInKindVault, StaxInKindBasketToken} from "../src/StaxInKindVault.sol";

contract Tok is ERC20 {
    uint8 private immutable _d;
    constructor(string memory s, uint8 d) ERC20(s, s) { _d = d; }
    function decimals() public view override returns (uint8) { return _d; }
    function mint(address to, uint256 a) external { _mint(to, a); }
}

/// Takes 1% on every transfer.
contract FeeTok is Tok {
    constructor() Tok("FEE", 18) {}
    function _update(address f, address t, uint256 v) internal override {
        if (f != address(0) && t != address(0)) {
            uint256 fee = v / 100;
            super._update(f, address(0xdead), fee);
            super._update(f, t, v - fee);
        } else super._update(f, t, v);
    }
}

/// Can be frozen: transfers out of the vault revert while frozen.
contract FreezeTok is Tok {
    bool public frozen;
    constructor() Tok("FRZ", 18) {}
    function setFrozen(bool f) external { frozen = f; }
    function _update(address f, address t, uint256 v) internal override {
        require(!frozen, "frozen");
        super._update(f, t, v);
    }
}

contract StaxInKindVaultTest is Test {
    StaxInKindVault v;
    Tok a; Tok b; Tok c6;
    address owner = address(0xA11CE);
    address alice = address(0xA1);
    address bob = address(0xB0);
    uint256 constant ID = 1;

    function setUp() public {
        v = new StaxInKindVault(owner);
        a = new Tok("AAA", 18);
        b = new Tok("BBB", 18);
        c6 = new Tok("CCC", 6);
        address[] memory as_ = new address[](3);
        as_[0] = address(a); as_[1] = address(b); as_[2] = address(c6);
        uint256[] memory u = new uint256[](3);
        u[0] = 0.01e18; u[1] = 0.25e18; u[2] = 3_500_000; // per 1e18 shares
        vm.prank(owner);
        v.createBasket(ID, "Moonshots", "sMOON", as_, u, 1_000_000e18);
        for (uint256 i = 0; i < 2; i++) {
            address w = i == 0 ? alice : bob;
            a.mint(w, 1_000e18); b.mint(w, 1_000_000e18); c6.mint(w, 1_000_000e6);
            vm.startPrank(w);
            a.approve(address(v), type(uint256).max);
            b.approve(address(v), type(uint256).max);
            c6.approve(address(v), type(uint256).max);
            vm.stopPrank();
        }
    }

    function _max() internal pure returns (uint256[] memory m) {
        m = new uint256[](3);
        m[0] = type(uint256).max; m[1] = type(uint256).max; m[2] = type(uint256).max;
    }

    function _token() internal view returns (StaxInKindBasketToken) {
        (address t,,,,,) = v.getBasket(ID);
        return StaxInKindBasketToken(t);
    }

    function test_firstMintUsesRecipe() public {
        vm.prank(alice);
        uint256[] memory amts = v.mint(ID, 10e18, _max(), alice, block.timestamp);
        assertEq(amts[0], 0.1e18);
        assertEq(amts[1], 2.5e18);
        assertEq(amts[2], 35_000_000);
        assertEq(_token().balanceOf(alice), 10e18);
        assertEq(v.holdings(ID, address(c6)), 35_000_000);
    }

    function test_secondMintProportionalAndRoundsUp() public {
        vm.prank(alice); v.mint(ID, 10e18, _max(), alice, block.timestamp);
        uint256[] memory p = v.previewMint(ID, 1e12 + 7);
        // c6 holdings 35e6 for 10e18 shares: (1e12+7)*35e6/10e18 = 3.5000000245 -> rounds up to 4
        assertEq(p[2], 4);
        vm.prank(bob); v.mint(ID, 3e18, _max(), bob, block.timestamp);
        assertEq(v.holdings(ID, address(b)), 2.5e18 + 0.75e18);
    }

    function test_redeemProportional() public {
        vm.prank(alice); v.mint(ID, 10e18, _max(), alice, block.timestamp);
        uint256 a0 = a.balanceOf(alice);
        vm.prank(alice); uint256[] memory out = v.redeem(ID, 4e18, alice);
        assertEq(out[0], 0.04e18);
        assertEq(a.balanceOf(alice) - a0, 0.04e18);
        assertEq(_token().totalSupply(), 6e18);
    }

    function test_fullExitLeavesNothing() public {
        vm.prank(alice); v.mint(ID, 10e18, _max(), alice, block.timestamp);
        vm.prank(alice); v.redeem(ID, 10e18, alice);
        assertEq(v.holdings(ID, address(a)), 0);
        assertEq(v.holdings(ID, address(c6)), 0);
        assertEq(c6.balanceOf(address(v)), 0);
    }

    function test_maxInProtects() public {
        uint256[] memory m = _max();
        m[1] = 2.5e18 - 1;
        vm.prank(alice);
        vm.expectRevert(abi.encodeWithSelector(StaxInKindVault.AboveMaxIn.selector, 1, 2.5e18, 2.5e18 - 1));
        v.mint(ID, 10e18, m, alice, block.timestamp);
    }

    function test_deadline() public {
        vm.warp(1000);
        vm.prank(alice);
        vm.expectRevert(StaxInKindVault.Expired.selector);
        v.mint(ID, 10e18, _max(), alice, 999);
    }

    function test_minShares() public {
        vm.prank(alice);
        vm.expectRevert(StaxInKindVault.TooFewShares.selector);
        v.mint(ID, 1e15 - 1, _max(), alice, block.timestamp);
    }

    function test_maxSupply() public {
        vm.prank(owner); v.setMaxSupply(ID, 5e18);
        vm.prank(alice);
        vm.expectRevert(StaxInKindVault.ExceedsMaxSupply.selector);
        v.mint(ID, 6e18, _max(), alice, block.timestamp);
    }

    function test_pauseBlocksMintNotRedeem() public {
        vm.prank(alice); v.mint(ID, 10e18, _max(), alice, block.timestamp);
        vm.prank(owner); v.setMintPaused(ID, true);
        vm.prank(bob);
        vm.expectRevert(StaxInKindVault.MintingPaused.selector);
        v.mint(ID, 1e18, _max(), bob, block.timestamp);
        vm.prank(alice); v.redeem(ID, 10e18, alice); // still works
    }

    function test_onlyOwnerAdmin() public {
        vm.prank(alice);
        vm.expectRevert();
        v.setMintPaused(ID, true);
        vm.prank(alice);
        vm.expectRevert();
        v.sweep(address(a), alice, 1);
        vm.prank(owner);
        vm.expectRevert(StaxInKindVault.OwnershipRenunciationDisabled.selector);
        v.renounceOwnership();
    }

    function test_createValidation() public {
        address[] memory as_ = new address[](2);
        uint256[] memory u = new uint256[](2);
        as_[0] = address(a); as_[1] = address(a); u[0] = 1; u[1] = 1;
        vm.startPrank(owner);
        vm.expectRevert(StaxInKindVault.DuplicateAsset.selector);
        v.createBasket(2, "x", "x", as_, u, 1);
        as_[1] = address(0x1234); // no code
        vm.expectRevert(StaxInKindVault.BadAssets.selector);
        v.createBasket(2, "x", "x", as_, u, 1);
        as_[1] = address(b); u[1] = 0;
        vm.expectRevert(StaxInKindVault.ZeroUnits.selector);
        v.createBasket(2, "x", "x", as_, u, 1);
        u[1] = 1;
        vm.expectRevert(StaxInKindVault.BasketAlreadyExists.selector);
        v.createBasket(ID, "x", "x", as_, u, 1);
        vm.stopPrank();
    }

    function test_communityBasket() public {
        address[] memory as_ = new address[](2);
        uint256[] memory u = new uint256[](2);
        as_[0] = address(a); as_[1] = address(b); u[0] = 1e18; u[1] = 2e18;
        // not allowlisted yet
        vm.prank(alice);
        vm.expectRevert(abi.encodeWithSelector(StaxInKindVault.AssetNotAllowed.selector, address(a)));
        v.createCommunityBasket("Mine", "sMINE", as_, u);
        // only owner can allowlist
        vm.prank(alice);
        vm.expectRevert();
        v.setAllowedAssets(as_, true);
        vm.prank(owner);
        v.setAllowedAssets(as_, true);
        vm.prank(alice);
        (uint256 id, address tok) = v.createCommunityBasket("Mine", "sMINE", as_, u);
        assertEq(id, 1000);
        assertEq(v.creatorOf(id), alice);
        assertTrue(tok != address(0));
        // second gets next id
        vm.prank(bob);
        (uint256 id2,) = v.createCommunityBasket("Bob", "sBOB", as_, u);
        assertEq(id2, 1001);
        // works end to end
        uint256[] memory m = new uint256[](2); m[0] = type(uint256).max; m[1] = type(uint256).max;
        vm.prank(alice); v.mint(id, 5e18, m, alice, block.timestamp);
        assertEq(StaxInKindBasketToken(tok).balanceOf(alice), 5e18);
        vm.prank(alice); v.redeem(id, 5e18, alice);
        assertEq(StaxInKindBasketToken(tok).balanceOf(alice), 0);
        // one non-allowlisted asset blocks it
        as_[1] = address(c6);
        vm.prank(alice);
        vm.expectRevert(abi.encodeWithSelector(StaxInKindVault.AssetNotAllowed.selector, address(c6)));
        v.createCommunityBasket("X", "sX", as_, u);
        // owner can de-list, owner can't take community ids
        as_[1] = address(b);
        vm.prank(owner); v.setAllowedAssets(as_, false);
        vm.prank(alice);
        vm.expectRevert(abi.encodeWithSelector(StaxInKindVault.AssetNotAllowed.selector, address(a)));
        v.createCommunityBasket("Y", "sY", as_, u);
        vm.prank(owner);
        vm.expectRevert(StaxInKindVault.BasketAlreadyExists.selector);
        v.createBasket(1000, "o", "o", as_, u, 1);
        // owner can still pause a community basket
        vm.prank(owner); v.setMintPaused(id, true);
        vm.prank(alice);
        vm.expectRevert(StaxInKindVault.MintingPaused.selector);
        v.mint(id, 5e18, m, alice, block.timestamp);
    }

    function test_basketTokenOnlyVault() public {
        StaxInKindBasketToken t = _token();
        vm.expectRevert(StaxInKindBasketToken.NotVault.selector);
        t.mint(alice, 1);
    }

    function test_feeOnTransferRejected() public {
        FeeTok f = new FeeTok();
        address[] memory as_ = new address[](1); as_[0] = address(f);
        uint256[] memory u = new uint256[](1); u[0] = 1e18;
        vm.prank(owner); v.createBasket(7, "f", "f", as_, u, 1e30);
        f.mint(alice, 100e18);
        vm.startPrank(alice);
        f.approve(address(v), type(uint256).max);
        uint256[] memory m = new uint256[](1); m[0] = type(uint256).max;
        vm.expectRevert(abi.encodeWithSelector(StaxInKindVault.TransferAmountMismatch.selector, address(f)));
        v.mint(7, 1e18, m, alice, block.timestamp);
        vm.stopPrank();
    }

    function test_frozenLegBecomesOwed() public {
        FreezeTok fz = new FreezeTok();
        address[] memory as_ = new address[](2); as_[0] = address(a); as_[1] = address(fz);
        uint256[] memory u = new uint256[](2); u[0] = 1e18; u[1] = 2e18;
        vm.prank(owner); v.createBasket(8, "z", "z", as_, u, 1e30);
        fz.mint(alice, 100e18);
        vm.startPrank(alice);
        fz.approve(address(v), type(uint256).max);
        uint256[] memory m = new uint256[](2); m[0] = type(uint256).max; m[1] = type(uint256).max;
        v.mint(8, 10e18, m, alice, block.timestamp);
        vm.stopPrank();

        fz.setFrozen(true);
        uint256 a0 = a.balanceOf(alice);
        vm.prank(alice); v.redeem(8, 10e18, alice);
        assertEq(a.balanceOf(alice) - a0, 10e18); // healthy leg paid
        assertEq(v.owedInKind(alice, address(fz)), 20e18); // frozen leg owed
        assertEq(v.totalAccounted(address(fz)), 20e18);

        vm.prank(alice);
        vm.expectRevert(StaxInKindVault.InKindTransferFailed.selector);
        v.withdrawInKind(address(fz));

        fz.setFrozen(false);
        vm.prank(alice); v.withdrawInKind(address(fz));
        assertEq(fz.balanceOf(alice), 100e18);
        assertEq(v.totalAccounted(address(fz)), 0);
    }

    function test_sweepOnlyExcess() public {
        vm.prank(alice); v.mint(ID, 10e18, _max(), alice, block.timestamp);
        a.mint(address(v), 5e18); // stray donation
        vm.prank(owner);
        vm.expectRevert(StaxInKindVault.SweepExceedsExcess.selector);
        v.sweep(address(a), owner, 5e18 + 1);
        vm.prank(owner); v.sweep(address(a), owner, 5e18);
        assertEq(a.balanceOf(owner), 5e18);
        // basket still fully backed
        vm.prank(alice); v.redeem(ID, 10e18, alice);
    }

    function test_donationDoesNotChangeShareMath() public {
        vm.prank(alice); v.mint(ID, 10e18, _max(), alice, block.timestamp);
        b.mint(address(v), 1_000e18);
        uint256[] memory p = v.previewMint(ID, 1e18);
        assertEq(p[1], 0.25e18);
    }

    function test_maxSharesFor() public {
        vm.prank(alice); v.mint(ID, 10e18, _max(), alice, block.timestamp);
        uint256[] memory av = new uint256[](3);
        av[0] = 0.05e18; av[1] = 10e18; av[2] = 100e6; // a is the bottleneck: 5e18 shares
        uint256 s = v.maxSharesFor(ID, av);
        assertEq(s, 5e18);
        uint256[] memory need = v.previewMint(ID, s);
        for (uint256 i = 0; i < 3; i++) assertLe(need[i], av[i]);
    }

    /// Existing holders are never diluted: for every asset, holdings per share never
    /// goes down after any mint or redeem (rounding always favours the basket).
    function testFuzz_backingPerShareNeverFalls(uint96[12] memory sizes, bool[12] memory who, bool[12] memory doRedeem) public {
        vm.prank(alice); v.mint(ID, 1e18, _max(), alice, block.timestamp); // seed
        Tok[3] memory t = [a, b, c6];
        for (uint256 k = 0; k < 12; k++) {
            address w = who[k] ? bob : alice;
            uint256 sh = bound(uint256(sizes[k]), 1e12, 50e18);
            uint256 supply0 = _token().totalSupply();
            uint256[3] memory h0;
            for (uint256 i = 0; i < 3; i++) h0[i] = v.holdings(ID, address(t[i]));
            if (doRedeem[k]) {
                uint256 bal = _token().balanceOf(w);
                if (bal < 1e12 || bal == supply0) continue; // keep supply > 0 to compare ratios
                sh = bound(sh, 1e12, bal);
                uint256[] memory p = v.previewRedeem(ID, sh);
                if (p[0] == 0 && p[1] == 0 && p[2] == 0) continue;
                vm.prank(w); v.redeem(ID, sh, w);
            } else {
                vm.prank(w); v.mint(ID, sh, _max(), w, block.timestamp);
            }
            uint256 supply1 = _token().totalSupply();
            for (uint256 i = 0; i < 3; i++) {
                uint256 h1 = v.holdings(ID, address(t[i]));
                // h1/supply1 >= h0/supply0
                assertGe(h1 * supply0, h0[i] * supply1, "backing per share fell");
                assertGe(t[i].balanceOf(address(v)), v.totalAccounted(address(t[i])));
            }
        }
    }

    /// A full round trip never returns more of any asset than was paid in.
    function testFuzz_roundTripNoGain(uint96 seedShares, uint96 shares) public {
        uint256 s0 = bound(uint256(seedShares), 1e15, 100e18);
        uint256 s1 = bound(uint256(shares), 1e12, 100e18);
        vm.prank(alice); v.mint(ID, s0, _max(), alice, block.timestamp);
        vm.prank(bob); uint256[] memory i = v.mint(ID, s1, _max(), bob, block.timestamp);
        vm.prank(bob); uint256[] memory o = v.redeem(ID, s1, bob);
        for (uint256 k = 0; k < 3; k++) assertLe(o[k], i[k]);
    }
}
