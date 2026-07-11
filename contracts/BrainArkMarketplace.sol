// SPDX-License-Identifier: MIT
pragma solidity ^0.8.20;

/**
 * @title BrainArkMarketplace
 * @notice Peer-to-peer marketplace for BrainArk RWA NFTs.
 *         Supports listings priced in BAK (native coin) or native value.
 *         Deployed as an upgradeable proxy on BrainArk Blockchain (Chain ID 1236).
 *
 * Proxy:  0x5C1A47d5E813211025e6653099BAAc89E8DeF9C3
 * Impl:   0xfCCD2f7230E161ccf5651B483190ba83710da16E
 */

import "@openzeppelin/contracts-upgradeable/access/OwnableUpgradeable.sol";
import "@openzeppelin/contracts-upgradeable/proxy/utils/Initializable.sol";
import "@openzeppelin/contracts-upgradeable/utils/ReentrancyGuardUpgradeable.sol";

interface IERC721 {
    function ownerOf(uint256 tokenId) external view returns (address);
    function transferFrom(address from, address to, uint256 tokenId) external;
    function isApprovedForAll(address owner, address operator) external view returns (bool);
}

contract BrainArkMarketplace is Initializable, OwnableUpgradeable, ReentrancyGuardUpgradeable {

    // ── Storage ──────────────────────────────────────────────────────────────

    address public admin;
    address public assetRegistry;
    address public treasury;

    uint256 public sellerFeePercent;   // e.g. 200 = 2%
    uint256 public constant FEE_BASE   = 10000;
    uint256 public constant DEFAULT_DURATION = 7776000; // 90 days

    uint256 public nextListingId;
    uint256 public totalVolume;

    struct Listing {
        uint256 id;
        uint256 assetId;
        address seller;
        uint256 priceInBAK;
        uint256 priceInNative;
        uint256 startTime;
        uint256 endTime;
        bool    active;
    }

    mapping(uint256 => Listing)  public listings;          // listingId => Listing
    mapping(uint256 => uint256)  public activeListingByAsset; // assetId => listingId
    uint256[]                    public activeListingIds;

    // ── Events ───────────────────────────────────────────────────────────────

    event AssetListed(uint256 indexed listingId, uint256 indexed assetId, address indexed seller, uint256 priceInBAK);
    event AssetSold(uint256 indexed listingId, uint256 indexed assetId, address indexed buyer, address seller, uint256 price);
    event ListingCancelled(uint256 indexed listingId, uint256 indexed assetId);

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
        sellerFeePercent = 200; // 2%
        nextListingId    = 1;
    }

    // ── Core: List Asset ─────────────────────────────────────────────────────

    /**
     * @notice List an RWA NFT for sale.
     * @param assetId       Token ID to list
     * @param priceInBAK    Price in BAK (wei). Set 0 to disable BAK purchases.
     * @param priceInNative Price in native coin (wei). Set 0 to disable native purchases.
     * @param duration      Listing duration in seconds
     */
    function listAsset(
        uint256 assetId,
        uint256 priceInBAK,
        uint256 priceInNative,
        uint256 duration
    ) external returns (uint256 listingId) {
        IERC721 ar = IERC721(assetRegistry);
        require(ar.ownerOf(assetId) == msg.sender, "Not asset owner");
        require(ar.isApprovedForAll(msg.sender, address(this)), "Marketplace not approved");
        require(priceInBAK > 0 || priceInNative > 0, "Must set a price");
        require(activeListingByAsset[assetId] == 0, "Already listed");

        listingId = nextListingId++;
        uint256 end = block.timestamp + (duration > 0 ? duration : DEFAULT_DURATION);

        listings[listingId] = Listing({
            id:            listingId,
            assetId:       assetId,
            seller:        msg.sender,
            priceInBAK:    priceInBAK,
            priceInNative: priceInNative,
            startTime:     block.timestamp,
            endTime:       end,
            active:        true
        });

        activeListingByAsset[assetId] = listingId;
        activeListingIds.push(listingId);

        emit AssetListed(listingId, assetId, msg.sender, priceInBAK);
    }

    // ── Core: Buy ─────────────────────────────────────────────────────────────

    /**
     * @notice Purchase a listed asset using BAK (native coin sent as msg.value).
     * @param listingId The listing to purchase
     */
    function buyWithBAK(uint256 listingId) external payable nonReentrant {
        Listing storage l = listings[listingId];
        require(l.active, "Listing not active");
        require(l.priceInBAK > 0, "BAK not accepted");
        require(msg.value == l.priceInBAK, "Wrong BAK amount");
        require(block.timestamp <= l.endTime, "Listing expired");

        _executeSale(listingId, l, msg.value);
    }

    /**
     * @notice Purchase a listed asset using native coin.
     * @param listingId The listing to purchase
     */
    function buyWithNative(uint256 listingId) external payable nonReentrant {
        Listing storage l = listings[listingId];
        require(l.active, "Listing not active");
        require(l.priceInNative > 0, "Native not accepted");
        require(msg.value == l.priceInNative, "Wrong amount");
        require(block.timestamp <= l.endTime, "Listing expired");

        _executeSale(listingId, l, msg.value);
    }

    function _executeSale(uint256 listingId, Listing storage l, uint256 price) internal {
        address buyer  = msg.sender;
        address seller = l.seller;
        uint256 assetId = l.assetId;

        require(seller != buyer, "Cannot buy own listing");

        uint256 fee        = (price * sellerFeePercent) / FEE_BASE;
        uint256 sellerGets = price - fee;

        l.active = false;
        delete activeListingByAsset[assetId];
        totalVolume += price;

        // Transfer NFT to buyer
        IERC721(assetRegistry).transferFrom(seller, buyer, assetId);

        // Pay seller
        (bool ok1,) = seller.call{value: sellerGets}("");
        require(ok1, "Seller payment failed");

        // Pay treasury fee
        if (fee > 0) {
            (bool ok2,) = treasury.call{value: fee}("");
            require(ok2, "Fee payment failed");
        }

        emit AssetSold(listingId, assetId, buyer, seller, price);
    }

    // ── Core: Cancel Listing ──────────────────────────────────────────────────

    function cancelListing(uint256 listingId) external {
        Listing storage l = listings[listingId];
        require(l.active, "Not active");
        require(l.seller == msg.sender || msg.sender == admin, "Not seller");

        l.active = false;
        delete activeListingByAsset[l.assetId];

        emit ListingCancelled(listingId, l.assetId);
    }

    // ── View ──────────────────────────────────────────────────────────────────

    function getActiveListings() external view returns (Listing[] memory) {
        uint256 count = 0;
        for (uint256 i = 0; i < activeListingIds.length; i++) {
            if (listings[activeListingIds[i]].active) count++;
        }
        Listing[] memory result = new Listing[](count);
        uint256 idx = 0;
        for (uint256 i = 0; i < activeListingIds.length; i++) {
            Listing storage l = listings[activeListingIds[i]];
            if (l.active) result[idx++] = l;
        }
        return result;
    }

    function totalListings() external view returns (uint256) {
        return nextListingId - 1;
    }

    // ── Admin ─────────────────────────────────────────────────────────────────

    function setFee(uint256 feePercent) external onlyAdmin {
        require(feePercent <= 500, "Max 5%");
        sellerFeePercent = feePercent;
    }

    function setTreasury(address _treasury) external onlyAdmin {
        treasury = _treasury;
    }
}
