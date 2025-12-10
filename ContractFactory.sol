// SPDX-License-Identifier: MIT
pragma solidity ^0.8.20;

import "@openzeppelin/contracts-upgradeable/proxy/utils/Initializable.sol";
import "@openzeppelin/contracts-upgradeable/proxy/utils/UUPSUpgradeable.sol";
import "@openzeppelin/contracts-upgradeable/access/OwnableUpgradeable.sol";
import "@openzeppelin/contracts/proxy/Clones.sol";
import "./EscrowTemplate.sol";
import "./CDT.sol";
import "./VestingTemplate.sol";
import "./MultiSigTemplate.sol";
import "./SwapTemplate.sol";

contract ContractFactory is Initializable, UUPSUpgradeable, OwnableUpgradeable {
    
    
    address public escrowTemplate;
    CDT public cdtToken;
    uint256 public creationFeeETH;
    uint256 public maxDiscountPercent;

    address public vestingTemplate;
    address public multiSigTemplate;
    address public swapTemplate;

    event ContractCreated(
        address indexed creator,
        address contractAddress,
        string templateType,
        address[] participants
    );
    event FeeChanged(uint256 newFee);
    event MaxDiscountPercentChanged(uint256 newRate);
    event CDTTokenChanged(address newCDTAddress);

    constructor() {
        _disableInitializers();
    }

    function initialize(
        address _initialOwner,
        address _escrowTemplate,
        address _cdtTokenAddress,
        uint256 _initialFee,
        uint256 _initialMaxDiscountPercent
    ) public initializer {
        __Ownable_init(_initialOwner);
        __UUPSUpgradeable_init();

        escrowTemplate = _escrowTemplate;
        cdtToken = CDT(_cdtTokenAddress);
        creationFeeETH = _initialFee;
        require(_initialMaxDiscountPercent <= 100, "Max discount cannot exceed 100%");
        maxDiscountPercent = _initialMaxDiscountPercent;
        
    }

    function _authorizeUpgrade(address newImplementation) internal override onlyOwner {}

     function _getRequiredFee(address _user) private view returns (uint256) {
        if (address(cdtToken) == address(0)) {
            return creationFeeETH;
        }
        uint256 userBalance = cdtToken.balanceOf(_user);
        uint256 wholeTokens = userBalance / (10**cdtToken.decimals());
        uint256 calculatedDiscountPercent = wholeTokens / 10;
        uint256 actualDiscountPercent = calculatedDiscountPercent > maxDiscountPercent
            ? maxDiscountPercent
            : calculatedDiscountPercent;
        uint256 discountAmount = (creationFeeETH * actualDiscountPercent) / 100;
        return creationFeeETH - discountAmount;
    }

    function _refundChange(address _user, uint256 _requiredFee) private {
        if (msg.value > _requiredFee) {
            (bool success, ) = payable(_user).call{value: msg.value - _requiredFee}("");
            require(success, "Failed to send back change");
        }
    }

    function createSwap(address _counterparty) external payable {
        require(_counterparty != address(0) && _counterparty != msg.sender, "Invalid counterparty");
        require(swapTemplate != address(0), "Swap template not set");
        
        uint256 requiredFee = _getRequiredFee(msg.sender);
        require(msg.value >= requiredFee, "Insufficient payment");

        address payable newSwap = payable(Clones.clone(swapTemplate));
        
        SwapTemplate(newSwap).initialize(msg.sender, _counterparty);

        _refundChange(msg.sender, requiredFee);

        address[] memory participants = new address[](2);
        participants[0] = msg.sender;
        participants[1] = _counterparty;
        emit ContractCreated(msg.sender, newSwap, "Swap", participants);
    }

    function createEscrow(address _buyer) external payable {
        require(_buyer != address(0) && _buyer != msg.sender, "Invalid buyer");
        require(escrowTemplate != address(0), "Escrow template not set");
        uint256 requiredFee = _getRequiredFee(msg.sender);
        require(msg.value >= requiredFee, "Insufficient payment");
        address payable newEscrow = payable(Clones.clone(escrowTemplate));
        EscrowTemplate(newEscrow).initialize(msg.sender, _buyer);
        _refundChange(msg.sender, requiredFee);
        address[] memory participants = new address[](2);
        participants[0] = msg.sender;
        participants[1] = _buyer;
        emit ContractCreated(msg.sender, newEscrow, "Escrow", participants);
    }

    function createVesting(address _beneficiary, uint256 _duration) external payable {
        require(_beneficiary != address(0), "Invalid beneficiary");
        require(_duration > 0, "Duration must be positive");
        require(vestingTemplate != address(0), "Vesting template not set");
        uint256 requiredFee = _getRequiredFee(msg.sender);
        require(msg.value >= requiredFee, "Insufficient payment");
        address payable newVesting = payable(Clones.clone(vestingTemplate));
        VestingTemplate(newVesting).initialize(_beneficiary, _duration);
        _refundChange(msg.sender, requiredFee);
        address[] memory participants = new address[](2);
        participants[0] = msg.sender;
        participants[1] = _beneficiary;
        emit ContractCreated(msg.sender, newVesting, "Vesting", participants);
    }

    function createMultiSig(address[] memory _owners, uint256 _requiredApprovals) external payable {
        require(_owners.length > 0, "Owners list is empty");
        require(_requiredApprovals > 0 && _requiredApprovals <= _owners.length, "Invalid required approvals count");
        require(multiSigTemplate != address(0), "MultiSig template not set");
        uint256 requiredFee = _getRequiredFee(msg.sender);
        require(msg.value >= requiredFee, "Insufficient payment");
        address payable newMultiSig = payable(Clones.clone(multiSigTemplate));
        MultiSigTemplate(newMultiSig).initialize(_owners, _requiredApprovals);
        _refundChange(msg.sender, requiredFee);
        emit ContractCreated(msg.sender, newMultiSig, "MultiSig", _owners);
    }


    // Адміністративні функції
    
    function setCreationFee(uint256 _newFee) external onlyOwner {
        creationFeeETH = _newFee;
        emit FeeChanged(_newFee);
    }

    function setMaxDiscountPercent(uint256 _newRate) external onlyOwner {
        require(_newRate <= 100, "Max discount cannot exceed 100%");
        maxDiscountPercent = _newRate;
        emit MaxDiscountPercentChanged(_newRate);
    }
    
    function setSwapTemplate(address _newTemplate) external onlyOwner {
        swapTemplate = _newTemplate;
    }

    function setEscrowTemplate(address _newTemplate) external onlyOwner {
        escrowTemplate = _newTemplate;
    }
    
    function setVestingTemplate(address _newTemplate) external onlyOwner {
        vestingTemplate = _newTemplate;
    }

    function setMultiSigTemplate(address _newTemplate) external onlyOwner {
        multiSigTemplate = _newTemplate;
    }

    function setCDT(address _cdtTokenAddress) external onlyOwner {
        require(_cdtTokenAddress != address(0), "Invalid address");
        cdtToken = CDT(_cdtTokenAddress);
        emit CDTTokenChanged(_cdtTokenAddress);
    }

    function withdrawFees() external onlyOwner {
        uint256 ethBalance = address(this).balance;
        if (ethBalance > 0) {
            (bool success, ) = payable(owner()).call{value: ethBalance}("");
            require(success, "Failed to withdraw ETH");
        }

        if (address(cdtToken) != address(0)) {
            uint256 cdtBalance = cdtToken.balanceOf(address(this));
            if (cdtBalance > 0) {
                cdtToken.transfer(owner(), cdtBalance);
            }
        }
    }
}