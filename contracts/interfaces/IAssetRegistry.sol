// SPDX-License-Identifier: MIT
pragma solidity ^0.8.20;

interface IAssetRegistry {
    function issueAsset(
        address to,
        string calldata assetType,
        string calldata name,
        string calldata description,
        string calldata image,
        string calldata externalUrl,
        bytes32 assetHash
    ) external payable returns (uint256 tokenId);

    function assetData(uint256 tokenId) external view returns (
        uint256 tokenId_,
        string memory assetType,
        uint256 stakedBAK,
        address issuer,
        uint256 issuedAt,
        bytes32 assetHash,
        bool isActive,
        bool isUnstaked
    );

    function assetMetadata(uint256 tokenId) external view returns (
        string memory name,
        string memory description,
        string memory image,
        string memory externalUrl
    );

    function ownerOf(uint256 tokenId) external view returns (address);
    function totalAssets() external view returns (uint256);

    function fundBAK(address issuer) external payable;
    function refundPreFunded(address issuer, uint256 amount) external;
    function preFundedBAK(address issuer) external view returns (uint256);

    function markAssetUnstaked(
        uint256 tokenId,
        address staker,
        uint256 netAmount,
        address treasury,
        uint256 fee
    ) external;

    function setOwnerPassword(uint256 tokenId, string calldata password) external;
    function verifyOwnerPassword(uint256 tokenId, string calldata password) external view returns (bool);
    function getEffectivePasswordHash(uint256 tokenId) external view returns (bytes32);
    function getAssetsByOwner(address owner) external view returns (uint256[] memory);

    function adminDirectSettle(uint256 tokenId, address recipient, uint256 amount) external;
}
