// SPDX-License-Identifier: MIT
pragma solidity ^0.8.20;

import "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import "@openzeppelin/contracts/token/ERC721/IERC721.sol";
import "@openzeppelin/contracts/utils/ReentrancyGuard.sol";

contract VestingTemplate is ReentrancyGuard {
    address public beneficiary;
    uint256 public releaseTime;

    event Initialized(address indexed beneficiary, uint256 releaseTime);
    event WithdrawnNative(address indexed to, uint256 amount);
    event WithdrawnERC20(address indexed to, address indexed token, uint256 amount);
    event WithdrawnERC721(address indexed to, address indexed token, uint256 tokenId);

    modifier onlyBeneficiary() {
        require(msg.sender == beneficiary, "Only beneficiary can call this");
        _;
    }

    modifier afterRelease() {
        require(block.timestamp >= releaseTime, "Vesting period not over");
        _;
    }

    function initialize(address _beneficiary, uint256 _duration) external {
        require(beneficiary == address(0), "Already initialized");
        require(_beneficiary != address(0), "Invalid beneficiary");
        
        beneficiary = _beneficiary;
        releaseTime = block.timestamp + _duration;
        
        emit Initialized(_beneficiary, releaseTime);
    }

    receive() external payable {}


    function withdrawNative() external nonReentrant onlyBeneficiary afterRelease {
        uint256 amount = address(this).balance;
        require(amount > 0, "No native balance to withdraw");

        (bool success, ) = beneficiary.call{value: amount}("");
        require(success, "Failed to withdraw native currency");
        
        emit WithdrawnNative(beneficiary, amount);
    }

    function withdrawERC20(address _tokenAddress) external nonReentrant onlyBeneficiary afterRelease {
        IERC20 token = IERC20(_tokenAddress);
        uint256 amount = token.balanceOf(address(this));
        require(amount > 0, "No token balance to withdraw");

        token.transfer(beneficiary, amount);
        
        emit WithdrawnERC20(beneficiary, _tokenAddress, amount);
    }

    function withdrawERC721(address _tokenAddress, uint256 _tokenId) external nonReentrant onlyBeneficiary afterRelease {
        IERC721 token = IERC721(_tokenAddress);
        require(token.ownerOf(_tokenId) == address(this), "Contract does not own this NFT");

        token.transferFrom(address(this), beneficiary, _tokenId);
        
        emit WithdrawnERC721(beneficiary, _tokenAddress, _tokenId);
    }
}