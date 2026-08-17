// SPDX-License-Identifier: MIT
pragma solidity ^0.8.36;

import { IPancakeSwapV3Factory, IPancakeSwapV3Pool, INonfungiblePositionManager, IPancakeSwapV3SwapRouter } from "./interfaces/PancakeSwapV3Interfaces.sol";
import {TickMath} from "v4-core/src/libraries/TickMath.sol";
import {LiquidityAmounts} from "v4-core/test/utils/LiquidityAmounts.sol";
import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {IERC721Receiver} from "@openzeppelin/contracts/token/ERC721/IERC721Receiver.sol";
import {ReentrancyGuard} from "@openzeppelin/contracts/utils/ReentrancyGuard.sol";

contract IngotLPVault is IERC721Receiver, ReentrancyGuard {
    IPancakeSwapV3Factory public immutable v3Factory;
    INonfungiblePositionManager public immutable positionManager;
    IPancakeSwapV3SwapRouter public immutable swapRouter;

    address public immutable XAUT;

    address public immutable token;       // the launched ERC20 (18 decimals)
    address public immutable creator;     // receives creatorBps share of fees
    address public immutable platform;    // receives platformBps share of fees
    uint16 public immutable creatorBps;   // e.g. 9000 = 90%
    uint16 public immutable platformBps;  // e.g. 1000 = 10%
    address public immutable factory;

    // True if `token` sorts below XAUT (i.e. token == token0 in the pool).
    bool public immutable tokenIsToken0;

    address public pool;
    uint256 public positionTokenId;
    bool public initialized;
    uint24 public poolFee;
    int24 public tickLower;
    int24 public tickUpper;

    event PositionCreated(uint256 indexed tokenId, uint256 tokenAmount, int24 tickLower, int24 tickUpper);

    event FeesCollected(uint256 xautAmount, uint256 tokenAmount, uint256 creatorXaut, uint256 creatorToken, uint256 platformXaut, uint256 platformToken);
    event Bought(address indexed recipient, uint256 xautIn, uint256 tokenOut);

    constructor(
        address _v3Factory,
        address _positionManager,
        address _swapRouter,
        address _xaut, // XAUt token address on BNB Chain (6 decimals)
        address _token,
        address _creator,
        address _platform,
        uint16 _creatorBps,
        uint16 _platformBps
    ) {
        require(_creatorBps + _platformBps == 10000, "IngotLPVault: bps must sum to 10000");
        require(_token != _xaut, "IngotLPVault: token cannot be XAUT");
        factory = msg.sender;
        v3Factory = IPancakeSwapV3Factory(_v3Factory);
        positionManager = INonfungiblePositionManager(_positionManager);
        swapRouter = IPancakeSwapV3SwapRouter(_swapRouter);

        XAUT = _xaut;
        token = _token;
        creator = _creator;
        platform = _platform;
        creatorBps = _creatorBps;
        platformBps = _platformBps;
        tokenIsToken0 = _token < _xaut;
    }

    function createOneSidedPosition(
        uint256 tokenAmount,
        uint24 fee,
        int24 tickLower_,
        int24 tickUpper_
    ) external nonReentrant {
        require(msg.sender == factory, "IngotLPVault: only factory");
        require(!initialized, "IngotLPVault: already initialized");
        require(IERC20(token).balanceOf(address(this)) >= tokenAmount, "IngotLPVault: token not funded");

        initialized = true;
        poolFee = fee;

        int24 spacing = v3Factory.feeAmountTickSpacing(fee);
        require(spacing != 0, "IngotLPVault: unsupported fee tier");
        require(
            tickLower_ % spacing == 0 && tickUpper_ % spacing == 0,
            "IngotLPVault: ticks misaligned with tickSpacing"
        );

        tickLower = tickLower_;
        tickUpper = tickUpper_;

        _initializePool(fee, tickLower_, tickUpper_);
        _mintPosition(tokenAmount, fee, tickLower_, tickUpper_);
    }

    function _initializePool(uint24 fee, int24 tickLower_, int24 tickUpper_) internal {
        (address token0, address token1) = tokenIsToken0 ? (token, XAUT) : (XAUT, token);

        int24 startTick = tokenIsToken0 ? tickLower_ : tickUpper_;
        uint160 startSqrtPriceX96 = TickMath.getSqrtPriceAtTick(startTick);

        pool = v3Factory.getPool(token0, token1, fee);
        if (pool == address(0)) {
            pool = v3Factory.createPool(token0, token1, fee);
        }

        try IPancakeSwapV3Pool(pool).initialize(startSqrtPriceX96) {} catch {}
    }

    function _mintPosition(
        uint256 tokenAmount,
        uint24 fee,
        int24 tickLower_,
        int24 tickUpper_
    ) internal {
        uint128 liquidity = _computeLiquidity(tokenAmount, tickLower_, tickUpper_);
        require(liquidity > 0, "IngotLPVault: zero liquidity");

        IERC20(token).approve(address(positionManager), tokenAmount);

        INonfungiblePositionManager.MintParams memory params = _buildMintParams(
            tokenAmount,
            fee,
            tickLower_,
            tickUpper_
        );

        (uint256 tokenId, uint128 mintedLiquidity, , ) = positionManager.mint(params);
        require(mintedLiquidity > 0, "IngotLPVault: mint produced no liquidity");
        positionTokenId = tokenId;

        emit PositionCreated(positionTokenId, tokenAmount, tickLower_, tickUpper_);
    }

    function _computeLiquidity(
        uint256 tokenAmount,
        int24 tickLower_,
        int24 tickUpper_
    ) internal view returns (uint128) {
        uint160 sqrtRatioLower = TickMath.getSqrtPriceAtTick(tickLower_);
        uint160 sqrtRatioUpper = TickMath.getSqrtPriceAtTick(tickUpper_);

        return tokenIsToken0
            ? LiquidityAmounts.getLiquidityForAmount0(sqrtRatioLower, sqrtRatioUpper, tokenAmount)
            : LiquidityAmounts.getLiquidityForAmount1(sqrtRatioLower, sqrtRatioUpper, tokenAmount);
    }

    function _buildMintParams(
        uint256 tokenAmount,
        uint24 fee,
        int24 tickLower_,
        int24 tickUpper_
    ) internal view returns (INonfungiblePositionManager.MintParams memory) {
        (address token0, address token1) = tokenIsToken0 ? (token, XAUT) : (XAUT, token);

        return INonfungiblePositionManager.MintParams({
            token0: token0,
            token1: token1,
            fee: fee,
            tickLower: tickLower_,
            tickUpper: tickUpper_,
            amount0Desired: tokenIsToken0 ? tokenAmount : 0,
            amount1Desired: tokenIsToken0 ? 0 : tokenAmount,
            amount0Min: 0,
            amount1Min: 0,
            recipient: address(this),
            deadline: block.timestamp + 60
        });
    }

    function buy(address recipient, uint256 xautAmountIn, uint256 minTokensOut)
        external
        nonReentrant
        returns (uint256 tokenOut)
    {
        require(initialized, "IngotLPVault: not initialized");
        require(xautAmountIn > 0, "IngotLPVault: no XAUT sent");
        require(recipient != address(0), "IngotLPVault: zero recipient");

        // CHANGED: pull XAUt directly from the caller instead of wrapping native currency
        IERC20(XAUT).transferFrom(msg.sender, address(this), xautAmountIn);

        IERC20(XAUT).approve(address(swapRouter), xautAmountIn);

        IPancakeSwapV3SwapRouter.ExactInputSingleParams memory params = IPancakeSwapV3SwapRouter.ExactInputSingleParams({
            tokenIn: XAUT,
            tokenOut: token,
            fee: poolFee,
            recipient: recipient,
            amountIn: xautAmountIn,
            amountOutMinimum: minTokensOut,
            sqrtPriceLimitX96: 0
        });

        tokenOut = swapRouter.exactInputSingle(params);
        emit Bought(recipient, xautAmountIn, tokenOut);
    }

    function collectFees() external nonReentrant {
        require(initialized, "IngotLPVault: not initialized");

        positionManager.decreaseLiquidity(
            INonfungiblePositionManager.DecreaseLiquidityParams({
                tokenId: positionTokenId,
                liquidity: 0,
                amount0Min: 0,
                amount1Min: 0,
                deadline: block.timestamp + 60
            })
        );

        (uint256 amount0, uint256 amount1) = positionManager.collect(
            INonfungiblePositionManager.CollectParams({
                tokenId: positionTokenId,
                recipient: address(this),
                amount0Max: type(uint128).max,
                amount1Max: type(uint128).max
            })
        );

        (uint256 xautCollected, uint256 tokenCollected) = tokenIsToken0 ? (amount1, amount0) : (amount0, amount1);

        uint256 creatorXaut = (xautCollected * creatorBps) / 10000;
        uint256 creatorToken = (tokenCollected * creatorBps) / 10000;
        uint256 platformXaut = xautCollected - creatorXaut;
        uint256 platformToken = tokenCollected - creatorToken;

        if (creatorXaut > 0) IERC20(XAUT).transfer(creator, creatorXaut);
        if (platformXaut > 0) IERC20(XAUT).transfer(platform, platformXaut);
        if (creatorToken > 0) IERC20(token).transfer(creator, creatorToken);
        if (platformToken > 0) IERC20(token).transfer(platform, platformToken);

        emit FeesCollected(xautCollected, tokenCollected, creatorXaut, creatorToken, platformXaut, platformToken);
    }

    function onERC721Received(address, address, uint256, bytes calldata) external pure override returns (bytes4) {
        return IERC721Receiver.onERC721Received.selector;
    }
    receive() external payable {}
}