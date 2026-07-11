// SPDX-License-Identifier: MIT
pragma solidity ^0.8.20;

/**
 * @title BrainArkVault
 * @notice Secure on-chain treasury vault for the BrainArk platform.
 *         Supports multi-admin withdrawal proposals with time-locks.
 *         Deployed as an upgradeable proxy on BrainArk Blockchain (Chain ID 1236).
 *
 * Proxy:  0x4210D86Db8b8B3Be0613fF924CD4AF0aDEC9C1A7
 * Impl:   0x1daf598a7a436f6f7b25a82cabc0a84b8357ba8a
 */

import "@openzeppelin/contracts-upgradeable/access/OwnableUpgradeable.sol";
import "@openzeppelin/contracts-upgradeable/proxy/utils/Initializable.sol";
import "@openzeppelin/contracts-upgradeable/utils/ReentrancyGuardUpgradeable.sol";

contract BrainArkVault is Initializable, OwnableUpgradeable, ReentrancyGuardUpgradeable {

    // ── Storage ──────────────────────────────────────────────────────────────

    uint256 public constant TIMELOCK_PERIOD  = 48 hours;
    uint256 public constant REQUIRED_APPROVALS = 2;

    mapping(address => bool) public isAdmin;
    address[]                public admins;

    uint256 public proposalCount;

    struct Proposal {
        uint256 id;
        address proposer;
        address recipient;
        uint256 amount;
        string  reason;
        uint256 proposedAt;
        uint256 approvalsCount;
        bool    executed;
        bool    cancelled;
        mapping(address => bool) approved;
    }

    mapping(uint256 => Proposal) public proposals;

    // ── Events ───────────────────────────────────────────────────────────────

    event Deposited(address indexed from, uint256 amount);
    event ProposalCreated(uint256 indexed id, address recipient, uint256 amount, string reason);
    event ProposalApproved(uint256 indexed id, address indexed approver);
    event ProposalExecuted(uint256 indexed id, address indexed recipient, uint256 amount);
    event ProposalCancelled(uint256 indexed id);
    event AdminAdded(address indexed admin);
    event AdminRemoved(address indexed admin);

    // ── Modifiers ────────────────────────────────────────────────────────────

    modifier onlyAdmin() {
        require(isAdmin[msg.sender] || msg.sender == owner(), "Not admin");
        _;
    }

    // ── Initializer ──────────────────────────────────────────────────────────

    function initialize(address[] calldata _admins) public initializer {
        __Ownable_init(msg.sender);
        __ReentrancyGuard_init();
        for (uint256 i = 0; i < _admins.length; i++) {
            isAdmin[_admins[i]] = true;
            admins.push(_admins[i]);
            emit AdminAdded(_admins[i]);
        }
    }

    // ── Deposit ───────────────────────────────────────────────────────────────

    receive() external payable {
        emit Deposited(msg.sender, msg.value);
    }

    function deposit() external payable {
        emit Deposited(msg.sender, msg.value);
    }

    // ── Proposals ─────────────────────────────────────────────────────────────

    /**
     * @notice Create a withdrawal proposal. Requires multi-admin approval + timelock.
     */
    function proposeWithdrawal(
        address recipient,
        uint256 amount,
        string calldata reason
    ) external onlyAdmin returns (uint256 id) {
        require(recipient != address(0), "Invalid recipient");
        require(amount > 0 && amount <= address(this).balance, "Invalid amount");

        id = ++proposalCount;
        Proposal storage p = proposals[id];
        p.id          = id;
        p.proposer    = msg.sender;
        p.recipient   = recipient;
        p.amount      = amount;
        p.reason      = reason;
        p.proposedAt  = block.timestamp;

        // Proposer auto-approves
        p.approved[msg.sender] = true;
        p.approvalsCount = 1;

        emit ProposalCreated(id, recipient, amount, reason);
        emit ProposalApproved(id, msg.sender);
    }

    /**
     * @notice Approve a pending withdrawal proposal.
     */
    function approveProposal(uint256 id) external onlyAdmin {
        Proposal storage p = proposals[id];
        require(!p.executed && !p.cancelled, "Proposal not pending");
        require(!p.approved[msg.sender], "Already approved");

        p.approved[msg.sender] = true;
        p.approvalsCount++;

        emit ProposalApproved(id, msg.sender);
    }

    /**
     * @notice Execute an approved proposal after the timelock period.
     */
    function executeProposal(uint256 id) external onlyAdmin nonReentrant {
        Proposal storage p = proposals[id];
        require(!p.executed && !p.cancelled, "Not pending");
        require(p.approvalsCount >= REQUIRED_APPROVALS, "Not enough approvals");
        require(block.timestamp >= p.proposedAt + TIMELOCK_PERIOD, "Timelock active");
        require(address(this).balance >= p.amount, "Insufficient balance");

        p.executed = true;

        (bool ok,) = p.recipient.call{value: p.amount}("");
        require(ok, "Transfer failed");

        emit ProposalExecuted(id, p.recipient, p.amount);
    }

    /**
     * @notice Cancel a pending proposal (proposer or owner only).
     */
    function cancelProposal(uint256 id) external {
        Proposal storage p = proposals[id];
        require(!p.executed && !p.cancelled, "Not pending");
        require(p.proposer == msg.sender || msg.sender == owner(), "Not proposer");
        p.cancelled = true;
        emit ProposalCancelled(id);
    }

    // ── Admin Management ─────────────────────────────────────────────────────

    function addAdmin(address _admin) external onlyOwner {
        require(!isAdmin[_admin], "Already admin");
        isAdmin[_admin] = true;
        admins.push(_admin);
        emit AdminAdded(_admin);
    }

    function removeAdmin(address _admin) external onlyOwner {
        require(isAdmin[_admin], "Not admin");
        isAdmin[_admin] = false;
        emit AdminRemoved(_admin);
    }

    // ── View ──────────────────────────────────────────────────────────────────

    function balance() external view returns (uint256) {
        return address(this).balance;
    }

    function getAdmins() external view returns (address[] memory) {
        return admins;
    }

    function hasApproved(uint256 id, address _admin) external view returns (bool) {
        return proposals[id].approved[_admin];
    }
}
