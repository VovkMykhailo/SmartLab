// SPDX-License-Identifier: MIT
pragma solidity ^0.8.20;

import "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import "@openzeppelin/contracts/token/ERC721/IERC721.sol";
import "@openzeppelin/contracts/utils/ReentrancyGuard.sol";

contract EscrowTemplate is ReentrancyGuard {
    address public seller;
    address public buyer;

    enum State { Created, Locked, Released, Refunded }
    State public currentState;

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

    struct AssetClaimProposal {
        address proposer;
        address token;
        uint256 amount;  
        uint256 tokenId; 
        bool isERC721;
        bool isConfirmed;
    }
    mapping(bytes32 => AssetClaimProposal) public assetProposals;

    event Initialized(address indexed seller, address indexed buyer);
    event DepositedNative(address indexed depositor, uint256 amount);
    event DepositedERC20(address indexed depositor, address indexed token, uint256 amount);
    event DepositedERC721(address indexed depositor, address indexed token, uint256 tokenId);
    event Locked();
    event Released(address indexed releasedBy);
    event Refunded(address indexed refundedBy);
    event ProposalCreated(bytes32 indexed proposalId, address indexed proposer, address token, uint256 value, bool isERC721);
    event ProposalConfirmed(bytes32 indexed proposalId, address indexed confirmer);

    modifier onlyParticipant() {
        require(msg.sender == seller || msg.sender == buyer, "Not a participant");
        _;
    }

    function initialize(address _seller, address _buyer) external {
        require(seller == address(0), "Already initialized");
        seller = _seller;
        buyer = _buyer;
        currentState = State.Created;
        emit Initialized(_seller, _buyer);
    }

    function depositNative() external payable onlyParticipant {
        require(currentState == State.Created, "Can only deposit in Created state");
        nativeDeposits[msg.sender] += msg.value;
        emit DepositedNative(msg.sender, msg.value);
    }

    function depositERC20(address _token, uint256 _amount) external onlyParticipant {
        require(currentState == State.Created, "Can only deposit in Created state");
        require(_amount > 0, "Amount must be greater than zero");
        erc20Deposits.push(ERC20Deposit(msg.sender, _token, _amount));
        IERC20(_token).transferFrom(msg.sender, address(this), _amount);
        emit DepositedERC20(msg.sender, _token, _amount);
    }

    function depositERC721(address _token, uint256 _tokenId) external onlyParticipant {
        require(currentState == State.Created, "Can only deposit in Created state");
        erc721Deposits.push(ERC721Deposit(msg.sender, _token, _tokenId));
        IERC721(_token).transferFrom(msg.sender, address(this), _tokenId);
        emit DepositedERC721(msg.sender, _token, _tokenId);
    }

    function lock() external onlyParticipant {
        require(currentState == State.Created, "Already locked or finished");
        currentState = State.Locked;
        emit Locked();
    }

    function release() external nonReentrant {
        require(msg.sender == seller, "Only seller can release");
        require(currentState == State.Locked, "Contract not locked");
        currentState = State.Released;
        _payoutToSingleRecipient(buyer);
        emit Released(msg.sender);
    }

    function refund() external nonReentrant {
        require(msg.sender == buyer, "Only buyer can refund");
        require(currentState == State.Locked, "Contract not locked");
        currentState = State.Refunded;
        _refundToDepositors();
        emit Refunded(msg.sender);
    }
    
    function _payoutToSingleRecipient(address recipient) private {
        uint256 totalNative = nativeDeposits[seller] + nativeDeposits[buyer];
        if (totalNative > 0) {
            (bool success, ) = recipient.call{value: totalNative}("");
            require(success, "Native transfer failed");
        }
        for (uint i = 0; i < erc20Deposits.length; i++) {
            ERC20Deposit memory deposit = erc20Deposits[i];
            IERC20(deposit.token).transfer(recipient, deposit.amount);
        }
        for (uint i = 0; i < erc721Deposits.length; i++) {
            ERC721Deposit memory deposit = erc721Deposits[i];
            IERC721(deposit.token).transferFrom(address(this), recipient, deposit.tokenId);
        }
    }

    function _refundToDepositors() private {

        if (nativeDeposits[seller] > 0) {
            (bool success, ) = seller.call{value: nativeDeposits[seller]}("");
            require(success, "Seller native refund failed");
        }
        if (nativeDeposits[buyer] > 0) {
            (bool success, ) = buyer.call{value: nativeDeposits[buyer]}("");
            require(success, "Buyer native refund failed");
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
    
    function proposeAssetClaim(address _token) external onlyParticipant {
        uint256 trackedBalance = 0;
        uint256 actualBalance;

        if (_token == address(0)) {
            actualBalance = address(this).balance;
            trackedBalance = nativeDeposits[seller] + nativeDeposits[buyer];
        } else {
            actualBalance = IERC20(_token).balanceOf(address(this));
            for(uint i=0; i<erc20Deposits.length; i++){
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
   
        require(IERC721(_token).ownerOf(_tokenId) == address(this), "Not owner of NFT");

        for(uint i=0; i < erc721Deposits.length; i++) {
            require(erc721Deposits[i].token != _token || erc721Deposits[i].tokenId != _tokenId, "NFT already tracked");
        }
        
        bytes32 proposalId = keccak256(abi.encodePacked("CLAIM_NFT", _token, _tokenId));
        assetProposals[proposalId] = AssetClaimProposal({
            proposer: msg.sender, token: _token, amount: 0,
            tokenId: _tokenId, isERC721: true, isConfirmed: false
        });
        emit ProposalCreated(proposalId, msg.sender, _token, _tokenId, true);
    }

    function confirmAssetClaim(bytes32 proposalId) external onlyParticipant {
        AssetClaimProposal storage proposal = assetProposals[proposalId];
        require(proposal.proposer != address(0), "Proposal does not exist");
        require(msg.sender != proposal.proposer, "Cannot confirm own proposal");
        require(!proposal.isConfirmed, "Already confirmed");

        proposal.isConfirmed = true;

        if (proposal.isERC721) {
            erc721Deposits.push(ERC721Deposit(proposal.proposer, proposal.token, proposal.tokenId));
        } else if(proposal.token == address(0)){
             nativeDeposits[proposal.proposer] += proposal.amount;
        } else {
             erc20Deposits.push(ERC20Deposit(proposal.proposer, proposal.token, proposal.amount));
        }
        emit ProposalConfirmed(proposalId, msg.sender);
    }

    receive() external payable {
        revert("Direct transfers not allowed. Use depositNative()");
    }
}

