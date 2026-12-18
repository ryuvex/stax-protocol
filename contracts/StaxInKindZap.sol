// SPDX-License-Identifier: MIT
pragma solidity ^0.8.28;

import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {SafeERC20} from "@openzeppelin/contracts/token/ERC20/utils/SafeERC20.sol";
import {ReentrancyGuard} from "@openzeppelin/contracts/utils/ReentrancyGuard.sol";
import {Ownable} from "@openzeppelin/contracts/access/Ownable.sol";
import {Ownable2Step} from "@openzeppelin/contracts/access/Ownable2Step.sol";
import {StaxInKindVault} from "./StaxInKindVault.sol";

/*//////////////////////////////////////////////////////////////////////////
StaxInKindZap: one-transaction buy and sell for StaxInKindVault baskets.

buy:  USDG -> (one swap per asset, through an allowlisted aggregator such as
      LI.FI) -> deposit into the vault -> basket tokens to the receiver.
sell: basket tokens -> redeem in kind to this contract -> (one swap per asset
      back to USDG) -> USDG to the receiver.

Holds nothing between transactions. Every call starts and ends with zero
allowances to the swap spenders, and any leftover tokens of the basket's
assets or USDG are returned to the caller (buy) or receiver (sell).

Swap calldata comes from the caller (the app requests a quote with this
contract as the sender and recipient). It can only be sent to targets the
owner has allowlisted, and the spender approved must also be allowlisted.
Bad calldata can only hurt the caller's own trade, which is bounded by
minShares / minUsdgOut. The owner can only change the allowlist.
//////////////////////////////////////////////////////////////////////////*/

contract StaxInKindZap is ReentrancyGuard, Ownable2Step {
    using SafeERC20 for IERC20;

    StaxInKindVault public immutable vault;
    IERC20 public immutable usdg;

    mapping(address => bool) public allowedTarget;

    struct Swap {
        address target;  // contract to call (aggregator)
        address spender; // address to approve for the input token
        uint256 amountIn; // exact input this swap spends
        bytes data;
    }

    error Expired();
    error ZeroAddress();
    error NotAllowed(address who);
    error LengthMismatch();
    error SwapFailed(uint256 index, bytes reason);
    error TooFewShares(uint256 got, uint256 min);
    error TooLittleUsdg(uint256 got, uint256 min);
    error InKindNotPaid(address asset);
    error OwnershipRenunciationDisabled();

    event TargetAllowed(address indexed target, bool allowed);
    event Bought(uint256 indexed basketId, address indexed buyer, address indexed receiver, uint256 usdgIn, uint256 shares);
    event Sold(uint256 indexed basketId, address indexed seller, address indexed receiver, uint256 shares, uint256 usdgOut);

    constructor(address owner_, StaxInKindVault vault_, IERC20 usdg_) Ownable(owner_) {
        if (address(vault_) == address(0) || address(usdg_) == address(0)) revert ZeroAddress();
        vault = vault_;
        usdg = usdg_;
    }

    function renounceOwnership() public view override onlyOwner {
        revert OwnershipRenunciationDisabled();
    }

    function setAllowedTarget(address target, bool allowed) external onlyOwner {
        if (target == address(0)) revert ZeroAddress();
        allowedTarget[target] = allowed;
        emit TargetAllowed(target, allowed);
    }

    /// @notice Spend USDG on each asset and mint basket tokens.
    /// @param swaps one entry per basket asset, in basket order; amountIn of each is in USDG.
    function buy(
        uint256 basketId,
        uint256 usdgIn,
        Swap[] calldata swaps,
        uint256 minShares,
        address receiver,
        uint256 deadline
    ) external nonReentrant returns (uint256 shares) {
        if (block.timestamp > deadline) revert Expired();
        if (receiver == address(0)) revert ZeroAddress();
        (, address[] memory assets,,,,) = vault.getBasket(basketId);
        if (swaps.length != assets.length) revert LengthMismatch();

        usdg.safeTransferFrom(msg.sender, address(this), usdgIn);

        uint256[] memory got = new uint256[](assets.length);
        for (uint256 i = 0; i < assets.length; i++) {
            uint256 before = IERC20(assets[i]).balanceOf(address(this));
            _swap(i, address(usdg), swaps[i]);
            got[i] = IERC20(assets[i]).balanceOf(address(this)) - before;
        }

        shares = vault.maxSharesFor(basketId, got);
        if (shares < minShares || shares == 0) revert TooFewShares(shares, minShares);

        for (uint256 i = 0; i < assets.length; i++) {
            if (got[i] > 0) IERC20(assets[i]).forceApprove(address(vault), got[i]);
        }
        vault.mint(basketId, shares, got, receiver, deadline);
        for (uint256 i = 0; i < assets.length; i++) {
            IERC20(assets[i]).forceApprove(address(vault), 0);
        }

        _refund(assets, msg.sender);
        emit Bought(basketId, msg.sender, receiver, usdgIn, shares);
    }

    /// @notice Redeem basket tokens in kind and swap every asset back to USDG.
    /// @param swaps one entry per basket asset, in basket order; amountIn is that asset's
    ///        redeem amount (use vault.previewRedeem).
    function sell(
        uint256 basketId,
        uint256 shares,
        Swap[] calldata swaps,
        uint256 minUsdgOut,
        address receiver,
        uint256 deadline
    ) external nonReentrant returns (uint256 usdgOut) {
        if (block.timestamp > deadline) revert Expired();
        if (receiver == address(0)) revert ZeroAddress();
        (address token, address[] memory assets,,,,) = vault.getBasket(basketId);
        if (swaps.length != assets.length) revert LengthMismatch();

        IERC20(token).safeTransferFrom(msg.sender, address(this), shares);
        uint256 usdgBefore = usdg.balanceOf(address(this));
        vault.redeem(basketId, shares, address(this));
        // Every leg must have been paid; an unpaid (frozen) leg would be owed to this
        // contract, so revert and let the user redeem in kind directly instead.
        for (uint256 i = 0; i < assets.length; i++) {
            if (vault.owedInKind(address(this), assets[i]) != 0) revert InKindNotPaid(assets[i]);
        }

        for (uint256 i = 0; i < assets.length; i++) {
            if (swaps[i].amountIn == 0) continue;
            _swap(i, assets[i], swaps[i]);
        }

        usdgOut = usdg.balanceOf(address(this)) - usdgBefore;
        if (usdgOut < minUsdgOut) revert TooLittleUsdg(usdgOut, minUsdgOut);
        usdg.safeTransfer(receiver, usdgOut);

        _refund(assets, receiver);
        emit Sold(basketId, msg.sender, receiver, shares, usdgOut);
    }

    function _swap(uint256 i, address tokenIn, Swap calldata s) internal {
        if (!allowedTarget[s.target]) revert NotAllowed(s.target);
        if (!allowedTarget[s.spender]) revert NotAllowed(s.spender);
        IERC20(tokenIn).forceApprove(s.spender, s.amountIn);
        (bool ok, bytes memory ret) = s.target.call(s.data);
        if (!ok) revert SwapFailed(i, ret);
        IERC20(tokenIn).forceApprove(s.spender, 0);
    }

    function _refund(address[] memory assets, address to) internal {
        for (uint256 i = 0; i < assets.length; i++) {
            uint256 bal = IERC20(assets[i]).balanceOf(address(this));
            if (bal > 0) IERC20(assets[i]).safeTransfer(to, bal);
        }
        uint256 u = usdg.balanceOf(address(this));
        if (u > 0) usdg.safeTransfer(to, u);
    }
}
