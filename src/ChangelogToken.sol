// SPDX-License-Identifier: MIT
pragma solidity 0.8.26;

import {ERC20} from "@openzeppelin/contracts/token/ERC20/ERC20.sol";

/// @notice Fixed-supply ERC-20 for Changelog.MD.
contract ChangelogToken is ERC20 {
    uint256 private constant WHOLE_TOKENS = 1_000_000_000;

    /// @dev The deploying factory receives the full supply for distribution.
    constructor() ERC20("Changelog.MD", "CHANGELOG") {
        _mint(msg.sender, WHOLE_TOKENS * 10 ** decimals());
    }
}
