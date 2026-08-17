// SPDX-License-Identifier: MIT

// IngotFactory (PancakeSwap V3 version)

pragma solidity ^0.8.36;

import "@openzeppelin/contracts/proxy/Clones.sol";
import "@openzeppelin/contracts/access/Ownable.sol";
import "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {IPancakeSwapV3Factory, INonfungiblePositionManager, IPancakeSwapV3SwapRouter} from "./interfaces/PancakeSwapV3Interfaces.sol";
import "./IngotToken.sol";
import "./IngotLPVault.sol";

contract IngotFactory is Ownable {
    address public immutable tokenImplementation;

    IPancakeSwapV3Factory public immutable v3Factory;
    INonfungiblePositionManager public immutable positionManager;
    IPancakeSwapV3SwapRouter public immutable swapRouter;
    address public immutable XAUT;

    address public platformTreasury;

    uint16 public creatorBps = 9000;
    uint16 public platformBps = 1000;

    uint24 public defaultFee = 10000;

    uint256 public creationFee;

    uint256 public constant TOTAL_SUPPLY = 21_000_000 ether; // 21M, 18 decimals

    // PancakeSwap V3 global tick bounds (TickMath.MIN_TICK / MAX_TICK)
    int24 public constant MIN_TICK = -887272;
    int24 public constant MAX_TICK = 887272;

    int24 public tickLower = -887200;
    int24 public tickUpper = 152000;

    struct LaunchInfo {
        address token;
        address vault;
        address creator;
    }

    struct TokenParams {
        string name;
        string symbol;
        string website;
        string telegram;
        string x;
        string logoURI;
    }

    LaunchInfo[] public allLaunches;
    mapping(address => uint256[]) public launchesByCreator;

    event TokenLaunched(
        address indexed token,
        address indexed vault,
        address indexed creator,
        string name,
        string symbol,
        string logoURI
    );

    event CreatorBoughtIn(address indexed token, address indexed creator, uint256 xautIn, uint256 tokenOut);

    event CreationFeeUpdated(uint256 newFee);
    event FeeSplitUpdated(uint16 creatorBps, uint16 platformBps);
    event PlatformTreasuryUpdated(address newTreasury);
    event DefaultFeeUpdated(uint24 fee);
    event TickRangeUpdated(int24 tickLower, int24 tickUpper);

    constructor(
        address initialOwner,
        uint256 initialCreationFee,
        address _v3Factory,
        address _positionManager,
        address _swapRouter,
        address _xaut,
        address _platformTreasury
    ) Ownable(initialOwner) {
        tokenImplementation = address(new IngotToken());
        creationFee = initialCreationFee;
        v3Factory = IPancakeSwapV3Factory(_v3Factory);
        positionManager = INonfungiblePositionManager(_positionManager);
        swapRouter = IPancakeSwapV3SwapRouter(_swapRouter);
        XAUT = _xaut;
        platformTreasury = _platformTreasury;
    }

    function createToken(
        string calldata name_,
        string calldata symbol_,
        string calldata website_,
        string calldata telegram_,
        string calldata x_,
        string calldata logoURI_,
        uint256 xautBuyAmount,
        uint256 minCreatorTokensOut
    ) external payable returns (address token, address vault) {
        _validateCreateToken(name_, symbol_, xautBuyAmount);

        TokenParams memory params = TokenParams({
            name: name_,
            symbol: symbol_,
            website: website_,
            telegram: telegram_,
            x: x_,
            logoURI: logoURI_
        });

        token = _deployToken(params);
        vault = _deployVault(token);

        _fundAndSeedVault(token, vault);

        if (xautBuyAmount > 0) {
            _creatorBuyIn(token, vault, xautBuyAmount, minCreatorTokensOut);
        }

        _recordLaunch(token, vault);

        emit TokenLaunched(token, vault, msg.sender, name_, symbol_, logoURI_);
    }

    function _validateCreateToken(
        string calldata name_,
        string calldata symbol_,
        uint256 xautBuyAmount
    ) internal view {
        require(msg.value >= creationFee, "IngotFactory: insufficient fee");
        require(bytes(name_).length > 0, "IngotFactory: name required");
        require(bytes(symbol_).length > 0, "IngotFactory: symbol required");
        require(v3Factory.feeAmountTickSpacing(defaultFee) != 0, "IngotFactory: unsupported fee tier");
        require(
            xautBuyAmount == 0 || IERC20(XAUT).allowance(msg.sender, address(this)) >= xautBuyAmount,
            "IngotFactory: approve XAUT before buying in"
        );
    }

    function _deployToken(TokenParams memory params) internal returns (address token) {
        token = Clones.clone(tokenImplementation);
        IngotToken(token).initialize(
            params.name,
            params.symbol,
            TOTAL_SUPPLY,
            msg.sender,
            address(this),
            params.website,
            params.telegram,
            params.x,
            params.logoURI
        );
    }

    function _deployVault(address token) internal returns (address vault) {
        vault = address(new IngotLPVault(
            address(v3Factory),
            address(positionManager),
            address(swapRouter),
            XAUT,
            token,
            msg.sender,
            platformTreasury,
            creatorBps,
            platformBps
        ));
    }

    function _fundAndSeedVault(address token, address vault) internal {
        IERC20(token).transfer(vault, TOTAL_SUPPLY);
        IngotLPVault(payable(vault)).createOneSidedPosition(
            TOTAL_SUPPLY,
            defaultFee,
            tickLower,
            tickUpper
        );
    }

    function _creatorBuyIn(
        address token,
        address vault,
        uint256 xautBuyAmount,
        uint256 minCreatorTokensOut
    ) internal {
        IERC20(XAUT).transferFrom(msg.sender, address(this), xautBuyAmount);
        IERC20(XAUT).approve(vault, xautBuyAmount);
        uint256 tokenOut = IngotLPVault(payable(vault)).buy(msg.sender, xautBuyAmount, minCreatorTokensOut);
        emit CreatorBoughtIn(token, msg.sender, xautBuyAmount, tokenOut);
    }

    function _recordLaunch(address token, address vault) internal {
        uint256 index = allLaunches.length;
        allLaunches.push(LaunchInfo({token: token, vault: vault, creator: msg.sender}));
        launchesByCreator[msg.sender].push(index);
    }

    function totalTokensCreated() external view returns (uint256) {
        return allLaunches.length;
    }

    function getLaunchesByCreator(address creator) external view returns (uint256[] memory) {
        return launchesByCreator[creator];
    }

    function getLaunch(uint256 index) external view returns (LaunchInfo memory) {
        return allLaunches[index];
    }

    /// @notice Convenience passthrough so apps can pull a token's full
    /// metadata (name, symbol, links, logo) via the factory without
    /// needing the token's ABI directly.
    function getTokenMetadata(address token) external view returns (IngotToken.TokenMetadata memory) {
        return IngotToken(token).getMetadata();
    }

    // --- admin controls ---

    function setCreationFee(uint256 newFee) external onlyOwner {
        creationFee = newFee;
        emit CreationFeeUpdated(newFee);
    }

    function setFeeSplit(uint16 _creatorBps, uint16 _platformBps) external onlyOwner {
        require(_creatorBps + _platformBps == 10000, "IngotFactory: bps must sum to 10000");
        creatorBps = _creatorBps;
        platformBps = _platformBps;
        emit FeeSplitUpdated(_creatorBps, _platformBps);
    }

    function setPlatformTreasury(address newTreasury) external onlyOwner {
        require(newTreasury != address(0), "IngotFactory: zero address");
        platformTreasury = newTreasury;
        emit PlatformTreasuryUpdated(newTreasury);
    }

    function setDefaultFee(uint24 fee) external onlyOwner {
        int24 spacing = v3Factory.feeAmountTickSpacing(fee);
        require(spacing != 0, "IngotFactory: unsupported fee tier");
        require(tickLower % spacing == 0, "IngotFactory: tickLower incompatible with new fee");
        require(tickUpper % spacing == 0, "IngotFactory: tickUpper incompatible with new fee");

        defaultFee = fee;
        emit DefaultFeeUpdated(fee);
    }

    /// @notice Update the one-sided LP tick range used by new launches.
    /// Must be aligned to the currently active fee tier's tick spacing.
    /// Existing launches are unaffected — their vault's position is
    /// already minted.
    function setTickRange(int24 newTickLower, int24 newTickUpper) external onlyOwner {
        require(newTickLower < newTickUpper, "IngotFactory: lower must be < upper");
        require(newTickLower >= MIN_TICK, "IngotFactory: tickLower out of range");
        require(newTickUpper <= MAX_TICK, "IngotFactory: tickUpper out of range");

        int24 spacing = v3Factory.feeAmountTickSpacing(defaultFee);
        require(spacing != 0, "IngotFactory: unsupported fee tier");
        require(newTickLower % spacing == 0, "IngotFactory: tickLower not aligned to tick spacing");
        require(newTickUpper % spacing == 0, "IngotFactory: tickUpper not aligned to tick spacing");

        tickLower = newTickLower;
        tickUpper = newTickUpper;
        emit TickRangeUpdated(newTickLower, newTickUpper);
    }

    function withdrawFees(address payable to) external onlyOwner {
        (bool sent, ) = to.call{value: address(this).balance}("");
        require(sent, "IngotFactory: withdraw failed");
    }
}