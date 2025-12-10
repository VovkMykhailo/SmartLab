// SPDX-License-Identifier: MIT
pragma solidity ^0.8.20;

import "@openzeppelin/contracts/utils/ReentrancyGuard.sol";

contract MultiSigTemplate is ReentrancyGuard {

    struct Transaction {
        address to;
        uint256 value;
        bytes data;
        bool executed;
        uint256 approvalCount;
    }

    address[] public owners;
    mapping(address => bool) public isOwner;
    uint256 public requiredApprovals;

    Transaction[] public transactions;
    mapping(uint256 => mapping(address => bool)) public confirmations;

    event Initialized(address[] owners, uint256 requiredApprovals);
    event TransactionSubmitted(address indexed owner, uint256 indexed txId, address to, uint256 value, bytes data);
    event TransactionConfirmed(address indexed owner, uint256 indexed txId);
    event TransactionExecuted(address indexed owner, uint256 indexed txId);
    event TransactionRevoked(address indexed owner, uint256 indexed txId);
    event DepositedNative(address indexed sender, uint256 amount);

    modifier onlyOwner() {
        require(isOwner[msg.sender], "Not an owner");
        _;
    }

    modifier txExists(uint256 _txId) {
        require(_txId < transactions.length, "Transaction does not exist");
        _;
    }

    modifier notExecuted(uint256 _txId) {
        require(!transactions[_txId].executed, "Transaction already executed");
        _;
    }

    function initialize(address[] memory _owners, uint256 _requiredApprovals) external {
        require(owners.length == 0, "Already initialized");
        require(_owners.length > 0, "Owners list is empty");
        require(_requiredApprovals > 0 && _requiredApprovals <= _owners.length, "Invalid required approvals count");

        for (uint i = 0; i < _owners.length; i++) {
            address owner = _owners[i];
            require(owner != address(0), "Invalid owner address");
            require(!isOwner[owner], "Duplicate owner");
            
            isOwner[owner] = true;
            owners.push(owner);
        }
        requiredApprovals = _requiredApprovals;
        
        emit Initialized(_owners, _requiredApprovals);
    }

    receive() external payable {
        emit DepositedNative(msg.sender, msg.value);
    }

    function submitTransaction(address _to, uint256 _value, bytes calldata _data) external onlyOwner returns (uint256 txId) {
        txId = transactions.length;
        transactions.push(Transaction({
            to: _to,
            value: _value,
            data: _data,
            executed: false,
            approvalCount: 0
        }));
        
        emit TransactionSubmitted(msg.sender, txId, _to, _value, _data);
        return txId;
    }

    function confirmTransaction(uint256 _txId) external onlyOwner txExists(_txId) notExecuted(_txId) {
        require(!confirmations[_txId][msg.sender], "Already confirmed");

        confirmations[_txId][msg.sender] = true;
        transactions[_txId].approvalCount++;
        
        emit TransactionConfirmed(msg.sender, _txId);
    }

    function revokeConfirmation(uint256 _txId) external onlyOwner txExists(_txId) notExecuted(_txId) {
        require(confirmations[_txId][msg.sender], "Not confirmed yet");

        confirmations[_txId][msg.sender] = false;
        transactions[_txId].approvalCount--;

        emit TransactionRevoked(msg.sender, _txId);
    }

    function executeTransaction(uint256 _txId) external onlyOwner txExists(_txId) notExecuted(_txId) nonReentrant {
        require(transactions[_txId].approvalCount >= requiredApprovals, "Not enough approvals");

        transactions[_txId].executed = true;
        
        (bool success, ) = transactions[_txId].to.call{value: transactions[_txId].value}(transactions[_txId].data);
        require(success, "Transaction execution failed");

        emit TransactionExecuted(msg.sender, _txId);
    }

    function getOwners() external view returns (address[] memory) {
        return owners;
    }

    function getTransactionCount() external view returns (uint256) {
        return transactions.length;
    }

    function getTransaction(uint256 _txId) external view txExists(_txId) returns (
        address to,
        uint256 value,
        bytes memory data,
        bool executed,
        uint256 approvalCount
    ) {
        Transaction storage txData = transactions[_txId];
        return (txData.to, txData.value, txData.data, txData.executed, txData.approvalCount);
    }
}