// SPDX-License-Identifier: MIT
pragma solidity ^0.8.20;

import "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import "@openzeppelin/contracts/token/ERC721/IERC721.sol";
import "@openzeppelin/contracts/utils/ReentrancyGuard.sol";

contract SwapTemplate is ReentrancyGuard {
    struct AssetClaimProposal {
        address proposer;
        address token;     
        uint256 amount;     
        uint256 tokenId;    
        bool isERC721;
        bool isConfirmed;
    }
    mapping(bytes32 => AssetClaimProposal) public assetProposals;

    event ProposalCreated(bytes32 indexed proposalId, address indexed proposer, address token, uint256 value, bool isERC721);
    event ProposalConfirmed(bytes32 indexed proposalId, address indexed confirmer);

    address public partyA;
    address public partyB;

    bool public isFinalized;
    bool public isCancelled;

    mapping(address => bool) public confirmations;

    struct ERC20Deposit {
        address depositor;
        address token;
        uint256 amount;
    }

    struct ERC721Deposit {
        address depositor;
        address token;
        uint256 tokenId;
    }

    mapping(address => uint256) public nativeDeposits;
    ERC20Deposit[] public erc20Deposits;
    ERC721Deposit[] public erc721Deposits;

    event Initialized(address indexed partyA, address indexed partyB);
    event DepositedNative(address indexed depositor, uint256 amount);
    event DepositedERC20(address indexed depositor, address indexed token, uint256 amount);
    event DepositedERC721(address indexed depositor, address indexed token, uint256 tokenId);
    event SwapConfirmed(address indexed party);
    event SwapConfirmationsReset();
    event Swapped();
    event Cancelled(address indexed cancelledBy);

    modifier onlyParticipant() {
        require(msg.sender == partyA || msg.sender == partyB, "Not a participant");
        _;
    }

    modifier activeState() {
        require(!isFinalized, "Swap already finalized");
        require(!isCancelled, "Swap cancelled");
        _;
    }

    function initialize(address _partyA, address _partyB) external {
        require(partyA == address(0), "Already initialized");
        require(_partyA != address(0) && _partyB != address(0), "Invalid participants");
        require(_partyA != _partyB, "Participants must be different");

        partyA = _partyA;
        partyB = _partyB;

        emit Initialized(_partyA, _partyB);
    }

    function depositNative() external payable onlyParticipant activeState {
        require(msg.value > 0, "Amount must be > 0");
        _resetConfirmations();
        nativeDeposits[msg.sender] += msg.value;
        emit DepositedNative(msg.sender, msg.value);
    }

    function depositERC20(address _token, uint256 _amount) external onlyParticipant activeState {
        require(_amount > 0, "Amount must be > 0");
        _resetConfirmations();
        
        erc20Deposits.push(ERC20Deposit(msg.sender, _token, _amount));
        IERC20(_token).transferFrom(msg.sender, address(this), _amount);
        
        emit DepositedERC20(msg.sender, _token, _amount);
    }

    function depositERC721(address _token, uint256 _tokenId) external onlyParticipant activeState {
        _resetConfirmations();

        erc721Deposits.push(ERC721Deposit(msg.sender, _token, _tokenId));
        IERC721(_token).transferFrom(msg.sender, address(this), _tokenId);
        
        emit DepositedERC721(msg.sender, _token, _tokenId);
    }

    function confirmSwap() external onlyParticipant activeState {
        require(!confirmations[msg.sender], "Already confirmed");
        confirmations[msg.sender] = true;
        emit SwapConfirmed(msg.sender);

        if (confirmations[partyA] && confirmations[partyB]) {
            _executeSwap();
        }
    }


    function cancelSwap() external onlyParticipant activeState nonReentrant {
        isCancelled = true;
        _refundAssets();
        emit Cancelled(msg.sender);
    }

    function _resetConfirmations() private {
        if (confirmations[partyA] || confirmations[partyB]) {
            confirmations[partyA] = false;
            confirmations[partyB] = false;
            emit SwapConfirmationsReset();
        }
    }

    function _executeSwap() private nonReentrant {
        isFinalized = true;

        uint256 balanceA = nativeDeposits[partyA];
        uint256 balanceB = nativeDeposits[partyB];

        if (balanceA > 0) {
            (bool success, ) = partyB.call{value: balanceA}("");
            require(success, "ETH transfer to B failed");
        }

        if (balanceB > 0) {
            (bool success, ) = partyA.call{value: balanceB}("");
            require(success, "ETH transfer to A failed");
        }

        for (uint i = 0; i < erc20Deposits.length; i++) {
            ERC20Deposit memory deposit = erc20Deposits[i];
            address recipient = (deposit.depositor == partyA) ? partyB : partyA;
            IERC20(deposit.token).transfer(recipient, deposit.amount);
        }

        for (uint i = 0; i < erc721Deposits.length; i++) {
            ERC721Deposit memory deposit = erc721Deposits[i];
            address recipient = (deposit.depositor == partyA) ? partyB : partyA;
            IERC721(deposit.token).transferFrom(address(this), recipient, deposit.tokenId);
        }

        emit Swapped();
    }

    function _refundAssets() private {

        if (nativeDeposits[partyA] > 0) {
            (bool success, ) = partyA.call{value: nativeDeposits[partyA]}("");
            require(success, "Refund ETH to A failed");
        }
        if (nativeDeposits[partyB] > 0) {
            (bool success, ) = partyB.call{value: nativeDeposits[partyB]}("");
            require(success, "Refund ETH to B failed");
        }

        for (uint i = 0; i < erc20Deposits.length; i++) {
            ERC20Deposit memory deposit = erc20Deposits[i];
            IERC20(deposit.token).transfer(deposit.depositor, deposit.amount);
        }

        for (uint i = 0; i < erc721Deposits.length; i++) {
            ERC721Deposit memory deposit = erc721Deposits[i];
            IERC721(deposit.token).transferFrom(address(this), deposit.depositor, deposit.tokenId);
        }
    }

    receive() external payable {
        revert("Use depositNative()");
    }

    function proposeAssetClaim(address _token) external onlyParticipant {
        uint256 trackedBalance = 0;
        uint256 actualBalance;

        if (_token == address(0)) {
            actualBalance = address(this).balance;
            trackedBalance = nativeDeposits[partyA] + nativeDeposits[partyB];
        } else {
            actualBalance = IERC20(_token).balanceOf(address(this));
            for(uint i = 0; i < erc20Deposits.length; i++){
                if(erc20Deposits[i].token == _token) trackedBalance += erc20Deposits[i].amount;
            }
        }
        
        uint256 claimableAmount = actualBalance - trackedBalance;
        require(claimableAmount > 0, "No untracked balance");

        bytes32 proposalId = keccak256(abi.encodePacked("CLAIM", _token, block.timestamp));
        assetProposals[proposalId] = AssetClaimProposal({
            proposer: msg.sender, token: _token, amount: claimableAmount,
            tokenId: 0, isERC721: false, isConfirmed: false
        });
        emit ProposalCreated(proposalId, msg.sender, _token, claimableAmount, false);
    }

    function proposeERC721Claim(address _token, uint256 _tokenId) external onlyParticipant {

        require(IERC721(_token).ownerOf(_tokenId) == address(this), "Contract does not own this NFT");

        for(uint i = 0; i < erc721Deposits.length; i++) {
            require(erc721Deposits[i].token != _token || erc721Deposits[i].tokenId != _tokenId, "NFT is part of the deal");
        }
        
        bytes32 proposalId = keccak256(abi.encodePacked("CLAIM_NFT", _token, _tokenId, block.timestamp));
        
        assetProposals[proposalId] = AssetClaimProposal({
            proposer: msg.sender, 
            token: _token, 
            amount: 0,          
            tokenId: _tokenId,  
            isERC721: true,     
            isConfirmed: false
        });

        emit ProposalCreated(proposalId, msg.sender, _token, _tokenId, true);
    }

    function confirmAssetClaim(bytes32 proposalId) external onlyParticipant {
        AssetClaimProposal storage proposal = assetProposals[proposalId];
        require(proposal.proposer != address(0), "Proposal does not exist");
        require(msg.sender != proposal.proposer, "Cannot confirm own proposal");
        require(!proposal.isConfirmed, "Already confirmed");

        proposal.isConfirmed = true;
        
        if (isFinalized || isCancelled) {
             _payoutClaimDirectly(proposal.proposer, proposal.token, proposal.amount, proposal.tokenId, proposal.isERC721);
         } else {
             if (proposal.isERC721) {
                 erc721Deposits.push(ERC721Deposit(proposal.proposer, proposal.token, proposal.tokenId));
             } else if(proposal.token == address(0)){
                 nativeDeposits[proposal.proposer] += proposal.amount;
             } else {
                 erc20Deposits.push(ERC20Deposit(proposal.proposer, proposal.token, proposal.amount));
             }

             if (confirmations[partyA] || confirmations[partyB]) {
                confirmations[partyA] = false;
                confirmations[partyB] = false;
                emit SwapConfirmationsReset();
             }
         }
        
        if (confirmations[partyA] || confirmations[partyB]) {
            confirmations[partyA] = false;
            confirmations[partyB] = false;
            emit SwapConfirmationsReset();
        }

        emit ProposalConfirmed(proposalId, msg.sender);
    }
    function _payoutClaimDirectly(address recipient, address token, uint256 amount, uint256 tokenId, bool isERC721) private {
        if (isERC721) {
            IERC721(token).transferFrom(address(this), recipient, tokenId);
        } else if (token == address(0)) {
            payable(recipient).transfer(amount);
        } else {
            IERC20(token).transfer(recipient, amount);
        }
    }
}