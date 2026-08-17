// SPDX-License-Identifier: MIT

pragma solidity ^0.8.36;

import "@openzeppelin/contracts-upgradeable/token/ERC20/ERC20Upgradeable.sol";
import "@openzeppelin/contracts-upgradeable/access/OwnableUpgradeable.sol";
import "@openzeppelin/contracts-upgradeable/proxy/utils/Initializable.sol";

contract IngotToken is Initializable, ERC20Upgradeable, OwnableUpgradeable {
    string public website;
    string public telegram;
    string public x;
    string public logoURI;

    struct TokenMetadata {
        string name;
        string symbol;
        uint8 decimals;
        uint256 totalSupply;
        address owner;
        string website;
        string telegram;
        string x;
        string logoURI;
    }

    event LogoURIUpdated(string newLogoURI);

    function initialize(
        string memory name_,
        string memory symbol_,
        uint256 totalSupply_,
        address owner_,
        address mintTo_,
        string memory website_,
        string memory telegram_,
        string memory x_,
        string memory logoURI_
    ) external initializer {
        __ERC20_init(name_, symbol_);
        __Ownable_init(owner_);

        website = website_;
        telegram = telegram_;
        x = x_;
        logoURI = logoURI_;

        _mint(mintTo_, totalSupply_);
    }

    function getMetadata() external view returns (TokenMetadata memory) {
        return TokenMetadata({
            name: name(),
            symbol: symbol(),
            decimals: decimals(),
            totalSupply: totalSupply(),
            owner: owner(),
            website: website,
            telegram: telegram,
            x: x,
            logoURI: logoURI
        });
    }
}