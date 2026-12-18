// SPDX-License-Identifier: MIT
pragma solidity ^0.8.28;

import {ERC20} from "@openzeppelin/contracts/token/ERC20/ERC20.sol";
import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {SafeERC20} from "@openzeppelin/contracts/token/ERC20/utils/SafeERC20.sol";
import {ReentrancyGuard} from "@openzeppelin/contracts/utils/ReentrancyGuard.sol";
import {Ownable} from "@openzeppelin/contracts/access/Ownable.sol";
import {Ownable2Step} from "@openzeppelin/contracts/access/Ownable2Step.sol";
import {Math} from "@openzeppelin/contracts/utils/math/Math.sol";

/*//////////////////////////////////////////////////////////////////////////
StaxInKindVault: ETF-style baskets created and redeemed in kind.

Why it exists
- StaxVaultV2 can only buy a stock through its own Uniswap pools, so it is
  limited to the ~25 stock tokens with usable pools. This vault never swaps.
  The app buys the stocks anywhere (Rialto, 0x, Uniswap...) and deposits
  them here; this vault only checks the proportions and mints the basket token.

How it works
- Each basket has a fixed list of assets and a per-share recipe (`units`):
  the amount of each asset backing 1e18 shares. The recipe is used only for
  the very first mint. After that, every mint must bring each asset in the
  same proportion as the basket already holds (rounded up), and every redeem
  pays each asset out in that proportion (rounded down). Rounding always
  favours the basket, so no sequence of mints and redeems can take out more
  than was put in.
- Holdings are tracked internally. Tokens sent to the contract directly are
  ignored by the share math (no donation / inflation games) and can only be
  swept by the owner up to the unaccounted excess.
- No oracles, no swaps, no fees in this contract. Stax charges its fee on the
  buy/sell swaps the app routes (e.g. a Rialto integrator fee paid to the Stax
  fee wallet), so this contract never handles USDG.

Safety properties
- Redeem can never be paused. Holders can always exit in kind.
- A leg whose transfer fails (paused or frozen token) is credited to
  `owedInKind` and can be pulled later with withdrawInKind; it never blocks
  the other legs.
- Fee-on-transfer or rebasing-on-transfer tokens are rejected at mint.
- The owner can: create baskets, pause/unpause minting, change a basket's
  max supply, and sweep tokens that are not accounted to any basket or debt.
  The owner cannot move basket holdings or owed balances.
//////////////////////////////////////////////////////////////////////////*/

contract StaxInKindBasketToken is ERC20 {
    error NotVault();

    address public immutable vault;

    constructor(string memory name_, string memory symbol_) ERC20(name_, symbol_) {
        vault = msg.sender;
    }

    function mint(address to, uint256 amount) external {
        if (msg.sender != vault) revert NotVault();
        _mint(to, amount);
    }

    function burn(address from, uint256 amount) external {
        if (msg.sender != vault) revert NotVault();
        _burn(from, amount);
    }
}

contract StaxInKindVault is ReentrancyGuard, Ownable2Step {
    using SafeERC20 for IERC20;

    uint256 public constant ONE_SHARE = 1e18;
    uint256 public constant MAX_ASSETS = 15;
    /// @dev Smallest mint or redeem, in shares. Keeps per-leg rounding loss negligible.
    uint256 public constant MIN_SHARES = 1e12;
    /// @dev The first mint of a basket must be at least this many shares.
    uint256 public constant MIN_INITIAL_SHARES = 1e15;

    error BasketAlreadyExists();
    error BasketDoesNotExist();
    error BadAssets();
    error DuplicateAsset();
    error ZeroUnits();
    error ZeroAddress();
    error ZeroMaxSupply();
    error MintingPaused();
    error Expired();
    error TooFewShares();
    error ExceedsMaxSupply();
    error LengthMismatch();
    error AboveMaxIn(uint256 index, uint256 required, uint256 maxIn);
    error TransferAmountMismatch(address asset);
    error NothingDeposited();
    error ZeroPayout();
    error NothingOwed();
    error InKindTransferFailed();
    error SweepExceedsExcess();
    error OwnershipRenunciationDisabled();
    error AssetNotAllowed(address asset);

    event BasketCreated(uint256 indexed basketId, address token, string name, address[] assets, uint256[] units);
    event MintPausedSet(uint256 indexed basketId, bool paused);
    event MaxSupplySet(uint256 indexed basketId, uint256 maxSupply);
    event Minted(uint256 indexed basketId, address indexed payer, address indexed receiver, uint256 shares, uint256[] amounts);
    event Redeemed(uint256 indexed basketId, address indexed owner, address indexed receiver, uint256 shares, uint256[] amounts);
    event InKindPaid(address indexed receiver, address indexed asset, uint256 amount);
    event Swept(address indexed asset, address indexed to, uint256 amount);
    event AssetAllowed(address indexed asset, bool allowed);
    event CommunityBasketCreated(uint256 indexed basketId, address indexed creator);

    struct Basket {
        address token;
        address[] assets;
        uint256[] units; // amount of each asset per 1e18 shares, used for the first mint only
        uint256 maxSupply;
        bool mintPaused;
        bool exists;
    }

    mapping(uint256 => Basket) internal baskets;
    /// @notice basketId => asset => amount held for that basket
    mapping(uint256 => mapping(address => uint256)) public holdings;
    /// @notice receiver => asset => amount owed from a redeem whose transfer failed
    mapping(address => mapping(address => uint256)) public owedInKind;
    /// @notice asset => total held for all baskets plus total owed. Anything above this is unaccounted.
    mapping(address => uint256) public totalAccounted;

    /// @notice stock tokens anyone may use in a community basket
    mapping(address => bool) public allowedAsset;
    /// @notice basketId => who created it (zero for owner-made baskets)
    mapping(uint256 => address) public creatorOf;
    /// @notice community baskets get ids from here up, so they never clash with owner-made ones
    uint256 public constant COMMUNITY_ID_START = 1000;
    uint256 public nextCommunityId = COMMUNITY_ID_START;
    uint256 public communityMaxSupply = 1_000_000_000e18;

    constructor(address owner_) Ownable(owner_) {}

    function renounceOwnership() public view override onlyOwner {
        revert OwnershipRenunciationDisabled();
    }

    // ------------------------------------------------------------------ admin

    function createBasket(
        uint256 basketId,
        string calldata name,
        string calldata symbol,
        address[] calldata assets,
        uint256[] calldata units,
        uint256 maxSupply
    ) external onlyOwner returns (address token) {
        if (basketId >= COMMUNITY_ID_START) revert BasketAlreadyExists();
        token = _create(basketId, name, symbol, assets, units, maxSupply, false);
    }

    /// @notice Anyone can create a basket from allowlisted stock tokens.
    function createCommunityBasket(
        string calldata name,
        string calldata symbol,
        address[] calldata assets,
        uint256[] calldata units
    ) external returns (uint256 basketId, address token) {
        basketId = nextCommunityId++;
        token = _create(basketId, name, symbol, assets, units, communityMaxSupply, true);
        creatorOf[basketId] = msg.sender;
        emit CommunityBasketCreated(basketId, msg.sender);
    }

    function setAllowedAssets(address[] calldata assets, bool allowed) external onlyOwner {
        for (uint256 i = 0; i < assets.length; i++) {
            if (assets[i] == address(0)) revert ZeroAddress();
            allowedAsset[assets[i]] = allowed;
            emit AssetAllowed(assets[i], allowed);
        }
    }

    function setCommunityMaxSupply(uint256 maxSupply) external onlyOwner {
        if (maxSupply == 0) revert ZeroMaxSupply();
        communityMaxSupply = maxSupply;
    }

    function _create(
        uint256 basketId,
        string calldata name,
        string calldata symbol,
        address[] calldata assets,
        uint256[] calldata units,
        uint256 maxSupply,
        bool checkAllowed
    ) internal returns (address token) {
        if (baskets[basketId].exists) revert BasketAlreadyExists();
        uint256 n = assets.length;
        if (n == 0 || n > MAX_ASSETS) revert BadAssets();
        if (units.length != n) revert LengthMismatch();
        if (maxSupply == 0) revert ZeroMaxSupply();
        for (uint256 i = 0; i < n; i++) {
            address a = assets[i];
            if (a == address(0) || a.code.length == 0) revert BadAssets();
            if (checkAllowed && !allowedAsset[a]) revert AssetNotAllowed(a);
            if (units[i] == 0) revert ZeroUnits();
            for (uint256 j = 0; j < i; j++) {
                if (assets[j] == a) revert DuplicateAsset();
            }
        }
        token = address(new StaxInKindBasketToken(name, symbol));
        Basket storage b = baskets[basketId];
        b.token = token;
        b.assets = assets;
        b.units = units;
        b.maxSupply = maxSupply;
        b.exists = true;
        emit BasketCreated(basketId, token, name, assets, units);
    }

    function setMintPaused(uint256 basketId, bool paused) external onlyOwner {
        Basket storage b = _basket(basketId);
        b.mintPaused = paused;
        emit MintPausedSet(basketId, paused);
    }

    function setMaxSupply(uint256 basketId, uint256 maxSupply) external onlyOwner {
        if (maxSupply == 0) revert ZeroMaxSupply();
        Basket storage b = _basket(basketId);
        b.maxSupply = maxSupply;
        emit MaxSupplySet(basketId, maxSupply);
    }

    /// @notice Recover tokens sent here by mistake. Only the amount above everything
    ///         held for baskets or owed to users can leave.
    function sweep(address asset, address to, uint256 amount) external onlyOwner nonReentrant {
        if (to == address(0)) revert ZeroAddress();
        uint256 bal = IERC20(asset).balanceOf(address(this));
        uint256 accounted = totalAccounted[asset];
        if (bal < accounted || amount > bal - accounted) revert SweepExceedsExcess();
        IERC20(asset).safeTransfer(to, amount);
        emit Swept(asset, to, amount);
    }

    // ------------------------------------------------------------------ views

    function getBasket(uint256 basketId)
        external view
        returns (address token, address[] memory assets, uint256[] memory units, uint256 maxSupply, bool mintPaused, uint256 supply)
    {
        Basket storage b = _basket(basketId);
        return (b.token, b.assets, b.units, b.maxSupply, b.mintPaused, IERC20(b.token).totalSupply());
    }

    /// @notice Amounts of each asset currently backing 1e18 shares (the recipe before the first mint).
    function assetsPerShare(uint256 basketId) external view returns (uint256[] memory amounts) {
        Basket storage b = _basket(basketId);
        uint256 supply = IERC20(b.token).totalSupply();
        amounts = new uint256[](b.assets.length);
        for (uint256 i = 0; i < b.assets.length; i++) {
            amounts[i] = supply == 0 ? b.units[i] : Math.mulDiv(holdings[basketId][b.assets[i]], ONE_SHARE, supply);
        }
    }

    /// @notice Exact amounts a mint of `shares` will pull (rounded up).
    function previewMint(uint256 basketId, uint256 shares) public view returns (uint256[] memory amounts) {
        Basket storage b = _basket(basketId);
        uint256 supply = IERC20(b.token).totalSupply();
        amounts = new uint256[](b.assets.length);
        for (uint256 i = 0; i < b.assets.length; i++) {
            amounts[i] = supply == 0
                ? Math.mulDiv(b.units[i], shares, ONE_SHARE, Math.Rounding.Ceil)
                : Math.mulDiv(holdings[basketId][b.assets[i]], shares, supply, Math.Rounding.Ceil);
        }
    }

    /// @notice Exact amounts a redeem of `shares` will pay (rounded down).
    function previewRedeem(uint256 basketId, uint256 shares) public view returns (uint256[] memory amounts) {
        Basket storage b = _basket(basketId);
        uint256 supply = IERC20(b.token).totalSupply();
        amounts = new uint256[](b.assets.length);
        if (supply == 0) return amounts;
        for (uint256 i = 0; i < b.assets.length; i++) {
            amounts[i] = Math.mulDiv(holdings[basketId][b.assets[i]], shares, supply);
        }
    }

    /// @notice Largest share amount the given asset amounts can mint (for building a mint from bought tokens).
    function maxSharesFor(uint256 basketId, uint256[] calldata available) external view returns (uint256 shares) {
        Basket storage b = _basket(basketId);
        if (available.length != b.assets.length) revert LengthMismatch();
        uint256 supply = IERC20(b.token).totalSupply();
        shares = type(uint256).max;
        for (uint256 i = 0; i < b.assets.length; i++) {
            uint256 per = supply == 0 ? b.units[i] : holdings[basketId][b.assets[i]];
            uint256 base = supply == 0 ? ONE_SHARE : supply;
            if (per == 0) continue;
            uint256 s = Math.mulDiv(available[i], base, per);
            if (s < shares) shares = s;
        }
        // ceil(per * s / base) <= available  <=>  per * s <= available * base,
        // so the floor above already guarantees every rounded-up leg fits.
        if (shares == type(uint256).max) shares = 0;
    }

    // ------------------------------------------------------------------ user

    /// @notice Deposit each asset in proportion and receive `shares` basket tokens.
    /// @param maxAmountsIn caller's ceiling for each leg (protects against the proportions moving).
    function mint(
        uint256 basketId,
        uint256 shares,
        uint256[] calldata maxAmountsIn,
        address receiver,
        uint256 deadline
    ) external nonReentrant returns (uint256[] memory amounts) {
        if (block.timestamp > deadline) revert Expired();
        if (receiver == address(0)) revert ZeroAddress();
        Basket storage b = _basket(basketId);
        if (b.mintPaused) revert MintingPaused();
        if (maxAmountsIn.length != b.assets.length) revert LengthMismatch();
        uint256 supply = IERC20(b.token).totalSupply();
        if (shares < MIN_SHARES || (supply == 0 && shares < MIN_INITIAL_SHARES)) revert TooFewShares();
        if (supply + shares > b.maxSupply) revert ExceedsMaxSupply();

        amounts = previewMint(basketId, shares);
        bool any;
        for (uint256 i = 0; i < amounts.length; i++) {
            uint256 amt = amounts[i];
            if (amt > maxAmountsIn[i]) revert AboveMaxIn(i, amt, maxAmountsIn[i]);
            if (amt == 0) continue;
            address a = b.assets[i];
            uint256 before = IERC20(a).balanceOf(address(this));
            IERC20(a).safeTransferFrom(msg.sender, address(this), amt);
            if (IERC20(a).balanceOf(address(this)) - before != amt) revert TransferAmountMismatch(a);
            holdings[basketId][a] += amt;
            totalAccounted[a] += amt;
            any = true;
        }
        if (!any) revert NothingDeposited();

        StaxInKindBasketToken(b.token).mint(receiver, shares);
        emit Minted(basketId, msg.sender, receiver, shares, amounts);
    }

    /// @notice Burn basket tokens and receive each asset in proportion. Never pausable.
    function redeem(uint256 basketId, uint256 shares, address receiver)
        external nonReentrant returns (uint256[] memory amounts)
    {
        if (receiver == address(0)) revert ZeroAddress();
        if (shares < MIN_SHARES) revert TooFewShares();
        Basket storage b = _basket(basketId);
        amounts = previewRedeem(basketId, shares);
        StaxInKindBasketToken(b.token).burn(msg.sender, shares);

        bool any;
        for (uint256 i = 0; i < amounts.length; i++) {
            uint256 amt = amounts[i];
            if (amt == 0) continue;
            address a = b.assets[i];
            holdings[basketId][a] -= amt;
            owedInKind[receiver][a] += amt; // stays in totalAccounted until paid
            any = true;
        }
        if (!any) revert ZeroPayout();
        emit Redeemed(basketId, msg.sender, receiver, shares, amounts);

        for (uint256 i = 0; i < amounts.length; i++) {
            if (amounts[i] != 0) _payInKind(receiver, b.assets[i], false);
        }
    }

    /// @notice Pull a leg that a redeem could not pay at the time (e.g. the token was paused).
    function withdrawInKind(address asset) external nonReentrant {
        if (owedInKind[msg.sender][asset] == 0) revert NothingOwed();
        _payInKind(msg.sender, asset, true);
    }

    // ------------------------------------------------------------------ internal

    function _basket(uint256 basketId) internal view returns (Basket storage b) {
        b = baskets[basketId];
        if (!b.exists) revert BasketDoesNotExist();
    }

    /// @dev Owed is zeroed before the transfer and restored if it fails, so a reverting or
    ///      false-returning token never blocks the other legs (unless `strict`).
    function _payInKind(address receiver, address asset, bool strict) internal {
        uint256 amount = owedInKind[receiver][asset];
        if (amount == 0) return;
        owedInKind[receiver][asset] = 0;
        totalAccounted[asset] -= amount;
        (bool ok, bytes memory data) = asset.call(abi.encodeCall(IERC20.transfer, (receiver, amount)));
        ok = ok && (data.length == 0 || (data.length >= 32 && abi.decode(data, (bool))));
        if (ok) {
            emit InKindPaid(receiver, asset, amount);
        } else {
            if (strict) revert InKindTransferFailed();
            owedInKind[receiver][asset] = amount;
            totalAccounted[asset] += amount;
        }
    }
}
