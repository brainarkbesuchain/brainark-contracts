# BrainArk Smart Contracts

Core smart contracts powering the BrainArk Real World Asset (RWA) platform on the BrainArk Blockchain (Chain ID 1236).

## Overview

BrainArk is a layer-1 blockchain built on Hyperledger Besu that enables real-world assets to be tokenized, staked, traded, and verified on-chain. BAK is the native coin of the network.

## Deployed Contracts

| Contract | Proxy Address | Implementation |
|----------|--------------|----------------|
| AssetRegistryCore (AR_V3) | `0xFf76Ea2EED588D0bFAF5466Bd0F20C3D980bd95D` | `0x53D639E3Ab1E24911AEb526ba8769f0CE51F60f8` |
| StakingManager (SM_V2) | `0x3071300Ee44211E3401925636f0D4F3F11eb13f5` | `0x7e6519703E7548F356a25EA99eD2E81075D7c4f6` |
| Marketplace | `0x5C1A47d5E813211025e6653099BAAc89E8DeF9C3` | `0xfCCD2f7230E161ccf5651B483190ba83710da16E` |
| BrainArkVault | `0x4210D86Db8b8B3Be0613fF924CD4AF0aDEC9C1A7` | `0x1daf598a7a436f6f7b25a82cabc0a84b8357ba8a` |
| Extensions | `0x32e5896381E8084Cd9177e9EEa68Fbc0411A5715` | — |
| Helper | `0xe4cc1A566e28c7ACFbefc57597C4b3DD67803Be4` | direct |
| ARBridge | `0xAf4bF9ACdd4e35eB32Ed06c87C7C1E0C96501964` | direct |

> All upgradeable proxies use a non-standard EIP-1967 implementation slot for enhanced security.

## Network

- **Chain Name:** BrainArk Blockchain
- **Chain ID:** 1236
- **Native Currency:** BAK (18 decimals)
- **RPC:** https://rpc.brainark.online
- **Explorer:** https://explorer.brainark.online

## Contracts

### AssetRegistryCore (AR_V3)
The central registry for all real-world assets on BrainArk. Handles:
- Minting asset NFTs with on-chain metadata
- BAK staking into assets at issuance
- Password-protected ownership verification
- Cross-module BAK custody (holds all BAK balances)
- Asset transfer and settlement

### StakingManager (SM_V2)
Manages the staking lifecycle for tokenized assets:
- `requestUnstake` — initiates unstake with password verification
- `executeUnstake` — processes payout, burns NFT, returns BAK to owner
- Configurable fee structure (treasury fee on unstake)
- Admin force-unstake capability for stuck positions

### Marketplace
Peer-to-peer NFT marketplace for RWA assets:
- List assets for sale priced in BAK
- `buyWithBAK` — purchase listed assets using native BAK
- `buyWithNative` — purchase using native coin
- 2% seller fee on completed sales
- 7-day default listing duration
- `getActiveListings` — on-chain view of all active listings

### BrainArkVault
Secure on-chain treasury and multi-signature vault:
- Holds platform treasury funds
- Supports withdrawal proposals and approvals
- Time-locked withdrawals for security

### ARBridge
Cross-chain bridge interface for BrainArk assets:
- Enables asset representation across chains
- Lock-and-mint bridge pattern

## Architecture

```
User
 │
 ├── AssetRegistryCore (holds ALL BAK)
 │    ├── issueAsset()      → mints NFT + locks BAK
 │    ├── fundBAK()         → receives BAK from modules
 │    └── refundPreFunded() → returns BAK to issuer on cancel
 │
 ├── StakingManager
 │    ├── requestUnstake()  → verifies password, queues
 │    └── executeUnstake()  → calls AR.markAssetUnstaked()
 │
 └── Marketplace
      ├── listAsset()       → lists NFT for sale
      ├── buyWithBAK()      → transfers NFT, pays seller
      └── cancelListing()   → removes listing
```

## Proxy Pattern

All major contracts use upgradeable proxies with a custom implementation slot:
```
slot: 0x360894a13ba1a3210667c828492db98dca3e2076cc3735a920a3ca505d382bbc
```

## Development

```bash
npm install
npx hardhat compile
npx hardhat test
```

### Connect to BrainArk Network

```js
const { ethers } = require("ethers");
const provider = new ethers.JsonRpcProvider("https://rpc.brainark.online");
const chainId = await provider.getNetwork(); // { chainId: 1236n }
```

## Links

- Website: https://brainark.online
- DApp: https://rwa.brainark.online
- Explorer: https://explorer.brainark.online
- Whitepaper: https://brainark.online/whitepaper
- Telegram: https://t.me/Brainark_Besu_BlockChain
- X: https://x.com/sdogcoin1

## License

MIT
