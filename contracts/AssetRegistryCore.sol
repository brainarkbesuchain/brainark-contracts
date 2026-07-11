// SPDX-License-Identifier: MIT
pragma solidity ^0.8.20;

/**
 * @title AssetRegistryCore
 * @notice Central registry for BrainArk Real World Assets (RWA).
 *         Holds all BAK balances, manages NFT minting, staking, and settlement.
 *         Deployed as an upgradeable proxy on BrainArk Blockchain (Chain ID 1236).
 *
 * Proxy:  0xFf76Ea2EED588D0bFAF5466Bd0F20C3D980bd95D
 * Impl:   0x53D639E3Ab1E24911AEb526ba8769f0CE51F60f8
 */

import "@openzeppelin/contracts-upgradeable/token/ERC721/ERC721Upgradeable.sol";
import "@openzeppelin/contracts-upgradeable/access/OwnableUpgradeable.sol";
import "@openzeppelin/contracts-upgradeable/proxy/utils/Initializable.sol";

contract AssetRegistryCore is Initializable, ERC721Upgradeable, OwnableUpgradeable {

    // ── Storage Layout (slots 0-20 — never reorder) ──────────────────────────

    uint256 public totalAssets;
    address public admin;
    address public stakingManager;
    address public claimSystem;
    address public marketplace;

    struct AssetData {
        uint256 tokenId;
        string  assetType;
        uint256 stakedBAK;
        address issuer;
        uint256 issuedAt;
        bytes32 assetHash;
        bool    isActive;
        bool    isUnstaked;
    }

    struct AssetMetadata {
        string name;
        string description;
        string image;
        string externalUrl;
    }

    mapping(uint256 => AssetData)     public assetData;
    mapping(uint256 => AssetMetadata) public assetMetadata;
    mapping(uint256 => bytes32)       public ownerPasswordHash;
    mapping(address => uint256[])     public assetsByOwner;

    // Pre-funded BAK per issuer (used by ClaimSystem campaigns)
    mapping(address => uint256) public preFundedBAK;

    // New variables append from slot 21+
    address public extensions;
    address public helper;

    // ── Events ───────────────────────────────────────────────────────────────

    event AssetIssued(uint256 indexed tokenId, address indexed issuer, uint256 stakedBAK, string assetType);
    event AssetSettled(uint256 indexed tokenId, address indexed recipient, uint256 bakAmount);
    event AssetUnstaked(uint256 indexed tokenId, address indexed owner, uint256 netBAK, uint256 fee);
    event BAKFunded(address indexed from, uint256 amount);
    event OwnerPasswordSet(uint256 indexed tokenId, address indexed owner);

    // ── Modifiers ────────────────────────────────────────────────────────────

    modifier onlyAdmin() {
        require(msg.sender == admin || msg.sender == owner(), "Not admin");
        _;
    }

    modifier onlyModule() {
        require(
            msg.sender == stakingManager ||
            msg.sender == claimSystem    ||
            msg.sender == marketplace    ||
            msg.sender == admin          ||
            msg.sender == owner(),
            "Not authorized module"
        );
        _;
    }

    // ── Initializer ──────────────────────────────────────────────────────────

    function initialize(address _admin) public initializer {
        __ERC721_init("BrainArk RWA", "BARKA");
        __Ownable_init(msg.sender);
        admin = _admin;
    }

    // ── Core: Issue Asset ─────────────────────────────────────────────────────

    /**
     * @notice Issue a new RWA asset NFT. BAK is sent as msg.value and locked in this contract.
     * @param to          Recipient of the NFT
     * @param assetType   Category string (e.g. "Real Estate", "Event Ticket")
     * @param name        Human-readable asset name
     * @param description Asset description
     * @param image       IPFS URI or URL for asset image
     * @param assetHash   keccak256 of the asset password (used for ownership verification)
     */
    function issueAsset(
        address to,
        string calldata assetType,
        string calldata name,
        string calldata description,
        string calldata image,
        string calldata externalUrl,
        bytes32 assetHash
    ) external payable onlyModule returns (uint256 tokenId) {
        require(msg.value > 0, "Must stake BAK");

        tokenId = ++totalAssets;

        assetData[tokenId] = AssetData({
            tokenId:    tokenId,
            assetType:  assetType,
            stakedBAK:  msg.value,
            issuer:     to,
            issuedAt:   block.timestamp,
            assetHash:  assetHash,
            isActive:   true,
            isUnstaked: false
        });

        assetMetadata[tokenId] = AssetMetadata({
            name:        name,
            description: description,
            image:       image,
            externalUrl: externalUrl
        });

        ownerPasswordHash[tokenId] = assetHash;
        assetsByOwner[to].push(tokenId);

        _mint(to, tokenId);

        emit AssetIssued(tokenId, to, msg.value, assetType);
    }

    // ── BAK Custody ──────────────────────────────────────────────────────────

    /**
     * @notice Fund BAK into this contract on behalf of an issuer (used by ClaimSystem).
     */
    function fundBAK(address issuer) external payable {
        require(msg.value > 0, "No BAK sent");
        preFundedBAK[issuer] += msg.value;
        emit BAKFunded(issuer, msg.value);
    }

    /**
     * @notice Refund pre-funded BAK back to issuer (called on campaign cancel).
     */
    function refundPreFunded(address issuer, uint256 amount) external onlyModule {
        require(preFundedBAK[issuer] >= amount, "Insufficient pre-funded");
        preFundedBAK[issuer] -= amount;
        (bool ok,) = issuer.call{value: amount}("");
        require(ok, "BAK refund failed");
    }

    // ── Unstake ──────────────────────────────────────────────────────────────

    /**
     * @notice Called by StakingManager to settle an unstake.
     *         Burns the NFT and pays BAK directly to owner and treasury.
     * @param tokenId   The asset token ID
     * @param staker    NFT owner (receives net BAK)
     * @param netAmount BAK to send to staker
     * @param treasury  Treasury address (receives fee)
     * @param fee       BAK fee amount
     */
    function markAssetUnstaked(
        uint256 tokenId,
        address staker,
        uint256 netAmount,
        address treasury,
        uint256 fee
    ) external onlyModule {
        require(!assetData[tokenId].isUnstaked, "Already unstaked");
        require(assetData[tokenId].stakedBAK >= netAmount + fee, "BAK mismatch");

        assetData[tokenId].isUnstaked = true;
        assetData[tokenId].isActive   = false;

        _burn(tokenId);

        if (netAmount > 0) {
            (bool ok1,) = staker.call{value: netAmount}("");
            require(ok1, "Staker payout failed");
        }
        if (fee > 0 && treasury != address(0)) {
            (bool ok2,) = treasury.call{value: fee}("");
            require(ok2, "Treasury payout failed");
        }

        emit AssetUnstaked(tokenId, staker, netAmount, fee);
    }

    // ── Password System ───────────────────────────────────────────────────────

    /**
     * @notice Set a new owner password after receiving a transferred/claimed asset.
     * @param tokenId  The asset to set password for
     * @param password Plaintext password — stored as keccak256 hash
     */
    function setOwnerPassword(uint256 tokenId, string calldata password) external {
        require(ownerOf(tokenId) == msg.sender, "Not owner");
        ownerPasswordHash[tokenId] = keccak256(abi.encodePacked(password));
        emit OwnerPasswordSet(tokenId, msg.sender);
    }

    /**
     * @notice Verify that a plaintext password matches the stored hash for a token.
     */
    function verifyOwnerPassword(uint256 tokenId, string calldata password) external view returns (bool) {
        return ownerPasswordHash[tokenId] == keccak256(abi.encodePacked(password));
    }

    /**
     * @notice Returns the effective password hash for a token.
     */
    function getEffectivePasswordHash(uint256 tokenId) external view returns (bytes32) {
        return ownerPasswordHash[tokenId];
    }

    // ── Admin ─────────────────────────────────────────────────────────────────

    function setModules(
        address _stakingManager,
        address _claimSystem,
        address _marketplace
    ) external onlyAdmin {
        stakingManager = _stakingManager;
        claimSystem    = _claimSystem;
        marketplace    = _marketplace;
    }

    function adminDirectSettle(uint256 tokenId, address recipient, uint256 amount) external onlyAdmin {
        require(address(this).balance >= amount, "Insufficient balance");
        (bool ok,) = recipient.call{value: amount}("");
        require(ok, "Settlement failed");
        emit AssetSettled(tokenId, recipient, amount);
    }

    // ── View ──────────────────────────────────────────────────────────────────

    function getAssetsByOwner(address owner) external view returns (uint256[] memory) {
        return assetsByOwner[owner];
    }

    receive() external payable {}
}
