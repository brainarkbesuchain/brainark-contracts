// SPDX-License-Identifier: MIT
pragma solidity ^0.8.20;

/**
 * @title StakingManager
 * @notice Manages the staking lifecycle for BrainArk RWA NFTs.
 *         Coordinates with AssetRegistryCore to verify ownership and settle payouts.
 *         Deployed as an upgradeable proxy on BrainArk Blockchain (Chain ID 1236).
 *
 * Proxy:  0x3071300Ee44211E3401925636f0D4F3F11eb13f5
 * Impl:   0x7e6519703E7548F356a25EA99eD2E81075D7c4f6
 */

import "@openzeppelin/contracts-upgradeable/access/OwnableUpgradeable.sol";
import "@openzeppelin/contracts-upgradeable/proxy/utils/Initializable.sol";
import "@openzeppelin/contracts-upgradeable/utils/ReentrancyGuardUpgradeable.sol";

interface IAssetRegistry {
    function assetData(uint256 tokenId) external view returns (
        uint256, string memory, uint256, address, uint256, bytes32, bool, bool
    );
    function ownerOf(uint256 tokenId) external view returns (address);
    function verifyOwnerPassword(uint256 tokenId, string calldata password) external view returns (bool);
    function markAssetUnstaked(uint256 tokenId, address staker, uint256 net, address treasury, uint256 fee) external;
    function getEffectivePasswordHash(uint256 tokenId) external view returns (bytes32);
}

contract StakingManager is Initializable, OwnableUpgradeable, ReentrancyGuardUpgradeable {

    // ── Storage ──────────────────────────────────────────────────────────────

    address public admin;
    address public assetRegistry;
    address public treasury;

    uint256 public unstakeFeePercent;   // e.g. 300 = 3%
    uint256 public constant FEE_BASE = 10000;

    enum UnstakeStatus { None, Requested, Executed }

    struct UnstakeRequest {
        uint256 tokenId;
        address staker;
        uint256 stakedBAK;
        uint256 requestedAt;
        UnstakeStatus status;
    }

    mapping(uint256 => UnstakeRequest) public unstakeRequests; // tokenId => request
    mapping(address => uint256[])      public stakerRequests;

    // ── Events ───────────────────────────────────────────────────────────────

    event UnstakeRequested(uint256 indexed tokenId, address indexed staker, uint256 stakedBAK);
    event UnstakeExecuted(uint256 indexed tokenId, address indexed staker, uint256 netBAK, uint256 fee);
    event FeeUpdated(uint256 newFeePercent);

    // ── Modifiers ────────────────────────────────────────────────────────────

    modifier onlyAdmin() {
        require(msg.sender == admin || msg.sender == owner(), "Not admin");
        _;
    }

    // ── Initializer ──────────────────────────────────────────────────────────

    function initialize(address _admin, address _registry, address _treasury) public initializer {
        __Ownable_init(msg.sender);
        __ReentrancyGuard_init();
        admin            = _admin;
        assetRegistry    = _registry;
        treasury         = _treasury;
        unstakeFeePercent = 300; // 3% default
    }

    // ── Core: Request Unstake ─────────────────────────────────────────────────

    /**
     * @notice Request to unstake an asset. Verifies ownership and password.
     * @param tokenId  The asset NFT token ID
     * @param password Plaintext password for ownership verification
     */
    function requestUnstake(uint256 tokenId, string calldata password) external nonReentrant {
        IAssetRegistry ar = IAssetRegistry(assetRegistry);

        require(ar.ownerOf(tokenId) == msg.sender, "Not asset owner");
        require(ar.verifyOwnerPassword(tokenId, password), "Invalid password");

        (, , uint256 stakedBAK, , , , bool isActive, bool isUnstaked) = ar.assetData(tokenId);
        require(isActive && !isUnstaked, "Asset not active");
        require(unstakeRequests[tokenId].status == UnstakeStatus.None, "Already requested");

        unstakeRequests[tokenId] = UnstakeRequest({
            tokenId:     tokenId,
            staker:      msg.sender,
            stakedBAK:   stakedBAK,
            requestedAt: block.timestamp,
            status:      UnstakeStatus.Requested
        });

        stakerRequests[msg.sender].push(tokenId);

        emit UnstakeRequested(tokenId, msg.sender, stakedBAK);
    }

    // ── Core: Execute Unstake ─────────────────────────────────────────────────

    /**
     * @notice Execute a pending unstake request. Burns NFT and pays BAK to staker.
     *         Called by the staker after requestUnstake.
     * @param tokenId The asset token ID to unstake
     */
    function executeUnstake(uint256 tokenId) external nonReentrant {
        UnstakeRequest storage req = unstakeRequests[tokenId];
        require(req.status == UnstakeStatus.Requested, "No pending request");
        require(req.staker == msg.sender || msg.sender == admin, "Not staker");

        req.status = UnstakeStatus.Executed;

        uint256 fee    = (req.stakedBAK * unstakeFeePercent) / FEE_BASE;
        uint256 netBAK = req.stakedBAK - fee;

        IAssetRegistry(assetRegistry).markAssetUnstaked(
            tokenId,
            req.staker,
            netBAK,
            treasury,
            fee
        );

        emit UnstakeExecuted(tokenId, req.staker, netBAK, fee);
    }

    // ── Admin ─────────────────────────────────────────────────────────────────

    /**
     * @notice Force-initialize staking record for a token (admin recovery tool).
     */
    function adminInitStaking(uint256 tokenId, address staker, uint256 stakedBAK) external onlyAdmin {
        require(unstakeRequests[tokenId].status == UnstakeStatus.None, "Already exists");
        unstakeRequests[tokenId] = UnstakeRequest({
            tokenId:     tokenId,
            staker:      staker,
            stakedBAK:   stakedBAK,
            requestedAt: block.timestamp,
            status:      UnstakeStatus.Requested
        });
    }

    /**
     * @notice Admin force-unstake for stuck positions.
     */
    function adminForceUnstake(uint256 tokenId) external onlyAdmin nonReentrant {
        UnstakeRequest storage req = unstakeRequests[tokenId];
        require(req.status == UnstakeStatus.Requested, "No pending request");
        req.status = UnstakeStatus.Executed;

        uint256 fee    = (req.stakedBAK * unstakeFeePercent) / FEE_BASE;
        uint256 netBAK = req.stakedBAK - fee;

        IAssetRegistry(assetRegistry).markAssetUnstaked(tokenId, req.staker, netBAK, treasury, fee);
        emit UnstakeExecuted(tokenId, req.staker, netBAK, fee);
    }

    function setFee(uint256 feePercent) external onlyAdmin {
        require(feePercent <= 1000, "Max 10%");
        unstakeFeePercent = feePercent;
        emit FeeUpdated(feePercent);
    }

    function setTreasury(address _treasury) external onlyAdmin {
        treasury = _treasury;
    }

    // ── View ──────────────────────────────────────────────────────────────────

    function getUnstakeRequest(uint256 tokenId) external view returns (UnstakeRequest memory) {
        return unstakeRequests[tokenId];
    }

    function getStakerRequests(address staker) external view returns (uint256[] memory) {
        return stakerRequests[staker];
    }
}
