// SPDX-License-Identifier: MIT
pragma solidity ^0.8.28;

import {Test} from "forge-std/Test.sol";
import {ERC20} from "@openzeppelin/contracts/token/ERC20/ERC20.sol";
import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {StaxInKindVault} from "../contracts/StaxInKindVault.sol";
import {StaxInKindZap} from "../contracts/StaxInKindZap.sol";

contract T is ERC20 {
    uint8 private immutable _d;
    constructor(string memory s, uint8 d) ERC20(s, s) { _d = d; }
    function decimals() public view override returns (uint8) { return _d; }
    function mint(address to, uint256 a) external { _mint(to, a); }
}

/// Stand-in for an aggregator: pulls `amountIn` of tokenIn from the caller, pays out at a fixed rate.
contract MockAgg {
    function swap(address tokenIn, address tokenOut, uint256 amountIn, uint256 num, uint256 den, address to) external {
        IERC20(tokenIn).transferFrom(msg.sender, address(this), amountIn);
        T(tokenOut).mint(to, amountIn * num / den);
    }
    /// Tries to take more than approved.
    function greedy(address tokenIn, uint256 amountIn) external {
        IERC20(tokenIn).transferFrom(msg.sender, address(this), amountIn + 1);
    }
}

contract StaxInKindZapTest is Test {
    StaxInKindVault v;
    StaxInKindZap z;
    MockAgg agg;
    T usdg; T a; T b;
    address owner = address(0xA11CE);
    address user = address(0xBEEF);
    uint256 constant ID = 1;

    function setUp() public {
        usdg = new T("USDG", 6);
        a = new T("AAA", 18);
        b = new T("BBB", 18);
        v = new StaxInKindVault(owner);
        z = new StaxInKindZap(owner, v, IERC20(address(usdg)));
        agg = new MockAgg();
        address[] memory as_ = new address[](2); as_[0] = address(a); as_[1] = address(b);
        uint256[] memory u = new uint256[](2); u[0] = 0.01e18; u[1] = 0.02e18; // $1 share if A=$60, B=$20
        vm.startPrank(owner);
        v.createBasket(ID, "Test", "sT", as_, u, 1e30);
        z.setAllowedTarget(address(agg), true);
        vm.stopPrank();
        usdg.mint(user, 1_000e6);
        vm.prank(user); usdg.approve(address(z), type(uint256).max);
    }

    // price A = $60 -> 1e6 usdg buys 1e18/60 A ; price B = $20
    function _buySwaps(uint256 usdA, uint256 usdB) internal view returns (StaxInKindZap.Swap[] memory s) {
        s = new StaxInKindZap.Swap[](2);
        s[0] = StaxInKindZap.Swap(address(agg), address(agg), usdA,
            abi.encodeCall(MockAgg.swap, (address(usdg), address(a), usdA, 1e12, 60, address(z))));
        s[1] = StaxInKindZap.Swap(address(agg), address(agg), usdB,
            abi.encodeCall(MockAgg.swap, (address(usdg), address(b), usdB, 1e12, 20, address(z))));
    }

    function test_buyThenSell() public {
        vm.prank(user);
        uint256 sh = z.buy(ID, 100e6, _buySwaps(60e6, 40e6), 1, user, block.timestamp);
        (address tok,,,,,) = v.getBasket(ID);
        assertEq(IERC20(tok).balanceOf(user), sh);
        assertApproxEqRel(sh, 100e18, 1e15);
        // zap keeps nothing
        assertEq(a.balanceOf(address(z)), 0);
        assertEq(b.balanceOf(address(z)), 0);
        assertEq(usdg.balanceOf(address(z)), 0);
        assertEq(usdg.allowance(address(z), address(agg)), 0);

        uint256[] memory out = v.previewRedeem(ID, sh);
        StaxInKindZap.Swap[] memory s = new StaxInKindZap.Swap[](2);
        s[0] = StaxInKindZap.Swap(address(agg), address(agg), out[0],
            abi.encodeCall(MockAgg.swap, (address(a), address(usdg), out[0], 60, 1e12, address(z))));
        s[1] = StaxInKindZap.Swap(address(agg), address(agg), out[1],
            abi.encodeCall(MockAgg.swap, (address(b), address(usdg), out[1], 20, 1e12, address(z))));
        vm.startPrank(user);
        IERC20(tok).approve(address(z), sh);
        uint256 u0 = usdg.balanceOf(user);
        uint256 got = z.sell(ID, sh, s, 99e6, user, block.timestamp);
        vm.stopPrank();
        assertEq(usdg.balanceOf(user) - u0, got);
        assertApproxEqRel(got, 100e6, 1e15);
        assertEq(a.allowance(address(z), address(agg)), 0);
    }

    function test_unevenSpendRefundsLeftovers() public {
        // overbuy B relative to the recipe: extra B comes back to the user
        vm.prank(user);
        z.buy(ID, 100e6, _buySwaps(60e6, 40e6 - 1e6), 1, user, block.timestamp);
        assertGt(b.balanceOf(user) + usdg.balanceOf(user), 0);
        assertEq(usdg.balanceOf(user), 900e6 + 1e6); // unspent 1 USDG refunded
    }

    function test_disallowedTarget() public {
        StaxInKindZap.Swap[] memory s = _buySwaps(60e6, 40e6);
        s[0].target = address(0xBAD);
        vm.prank(user);
        vm.expectRevert(abi.encodeWithSelector(StaxInKindZap.NotAllowed.selector, address(0xBAD)));
        z.buy(ID, 100e6, s, 1, user, block.timestamp);
    }

    function test_minShares() public {
        vm.prank(user);
        vm.expectRevert();
        z.buy(ID, 100e6, _buySwaps(60e6, 40e6), 200e18, user, block.timestamp);
    }

    function test_cannotOverPull() public {
        StaxInKindZap.Swap[] memory s = _buySwaps(60e6, 40e6);
        s[0].data = abi.encodeCall(MockAgg.greedy, (address(usdg), 60e6));
        vm.prank(user);
        vm.expectRevert();
        z.buy(ID, 100e6, s, 1, user, block.timestamp);
    }

    function test_onlyOwnerAllowlist() public {
        vm.prank(user);
        vm.expectRevert();
        z.setAllowedTarget(user, true);
    }
}
