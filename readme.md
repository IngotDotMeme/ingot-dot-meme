# Ingot Protocol (V1)

Core smart contracts powering [ingot.meme](https://ingot.meme). This repository contains the V1 factory and vault architecture for launching meme tokens on BNB Chain, natively paired with **XAUT** (Tether Gold) via PancakeSwap V3.

## 📦 Architecture

### `IngotFactory.sol`
The main entry point and registry for launching new tokens.
* **Gas-Efficient Deployments:** Uses OpenZeppelin `Clones` (EIP-1167 minimal proxies) to deploy `IngotToken` contracts.
* **Automated Setup:** Deploys the token, deploys a dedicated `IngotLPVault`, and seeds the vault with the entire 21M token supply.
* **Creator Buy-in:** Allows creators to buy their own token supply at launch using XAUT.
* **Admin Controls:** Manage creation fees, platform/creator fee splits, default pool fees, tick ranges, and protocol treasury.

### `IngotLPVault.sol`
A dedicated liquidity management vault deployed for *every* launched token.
* **One-Sided LP:** Holds the PancakeSwap V3 LP NFT and manages a concentrated one-sided liquidity position.
* **Direct Swaps:** Allows users to buy the launched token directly through the vault using XAUT.
* **Automated Fee Harvesting:** Collects trading fees from the V3 position and splits them between the token creator (default 90%) and the Ingot platform (default 10%).

### `IngotToken.sol`
The ERC20 implementation used as the base template for clones.
* **Fixed Supply:** 21,000,000 tokens (18 decimals).
* **On-Chain Metadata:** Stores project links (Website, Telegram, X, Logo URI) directly on-chain for easy frontend indexing.

---

## 🔄 Launch Flow

1. **Creator calls `createToken()`** on the `IngotFactory`, passing metadata, paying the creation fee (in BNB), and optionally providing an XAUT allowance for a creator buy-in.
2. **Factory deploys `IngotToken`** (via Clone) and initializes metadata.
3. **Factory deploys `IngotLPVault`** linked to the new token.
4. **Factory transfers 100% of the token supply** to the Vault.
5. **Vault creates a One-Sided V3 Position** using the predefined tick ranges.
6. **(Optional) Vault executes a buy** for the creator using their provided XAUT.
7. **Launch is recorded** in the factory's `allLaunches` array.

---

## ⚙️ Admin Controls (Factory)

* `setCreationFee()`: Update the BNB cost to launch a new token.
* `setFeeSplit()`: Adjust the LP fee revenue split between creator and platform (must sum to 10000 bps).
* `setDefaultFee()`: Change the PancakeSwap V3 pool fee tier for new launches.
* `setTickRange()`: Adjust the one-sided LP tick boundaries for new launches.
* `withdrawFees()`: Withdraw accumulated BNB creation fees to the platform treasury.

---

## ⚠️ Note
This is **Version 1** of the Ingot protocol architecture. Existing vaults and tokens are immutable once deployed; admin updates only affect *future* launches.