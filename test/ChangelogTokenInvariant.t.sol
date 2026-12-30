// SPDX-License-Identifier: MIT
pragma solidity 0.8.26;

import {ChangelogToken} from "../src/ChangelogToken.sol";
import {TokenTestBase} from "./TokenTestBase.sol";

/// @dev All destinations stay inside the actor set. Compute limits from the expected
/// ledger so a bad balance or allowance cannot influence subsequent inputs.
contract ChangelogTokenHandler is TokenTestBase {
    ChangelogToken private immutable token;
    address[4] private actors;
    mapping(address => uint256) public expectedBalance;
    mapping(address => mapping(address => uint256)) public expectedAllowance;
    bool public unexpectedResult;

    constructor(ChangelogToken token_, address[4] memory actors_) {
        token = token_;
        actors = actors_;
        expectedBalance[actors[0]] = SUPPLY;
    }

    function transfer(uint256 fromSeed, uint256 toSeed, uint256 valueSeed) external {
        address from = _actor(fromSeed);
        address to = _actor(toSeed);
        uint256 balance = expectedBalance[from];
        uint256 value = _amount(valueSeed, balance);
        if (_execute(from, abi.encodeCall(token.transfer, (to, value)), value <= balance)) {
            _move(from, to, value);
        }
    }

    function approve(uint256 ownerSeed, uint256 spenderSeed, uint256 value, uint8 mode) external {
        address owner = _actor(ownerSeed);
        address spender = _actor(spenderSeed);
        // Mix arbitrary uint256 approvals with revocation, infinite approval and spendable limits.
        if (mode % 4 == 1) value = 0;
        if (mode % 4 == 2) value = type(uint256).max;
        if (mode % 4 == 3) value %= expectedBalance[owner] + 1;
        if (_execute(owner, abi.encodeCall(token.approve, (spender, value)), true)) {
            expectedAllowance[owner][spender] = value;
        }
    }

    function transferFrom(uint256 spenderSeed, uint256 fromSeed, uint256 toSeed, uint256 valueSeed) external {
        address spender = _actor(spenderSeed);
        address from = _actor(fromSeed);
        address to = _actor(toSeed);
        uint256 balance = expectedBalance[from];
        uint256 approved = expectedAllowance[from][spender];
        uint256 limit = balance < approved ? balance : approved;
        uint256 value = _amount(valueSeed, limit);
        if (_execute(spender, abi.encodeCall(token.transferFrom, (from, to, value)), value <= limit)) {
            _move(from, to, value);
            if (approved != type(uint256).max) expectedAllowance[from][spender] -= value;
        }
    }

    function _actor(uint256 seed) private view returns (address) {
        return actors[seed % actors.length];
    }

    function _amount(uint256 seed, uint256 limit) private pure returns (uint256) {
        if (seed <= limit) return seed;
        // Exercise both sides of the spending boundary, even for empty accounts.
        if (seed % 4 == 0) return limit;
        if (seed % 4 == 1) return limit + 1;
        return seed % (limit + 1);
    }

    function _move(address from, address to, uint256 value) private {
        expectedBalance[from] -= value;
        expectedBalance[to] += value;
    }

    // Forge can discard reverting handler calls. Keep any mismatch visible to the invariant.
    function _execute(address caller, bytes memory data, bool valid) private returns (bool) {
        vm.prank(caller);
        (bool success, bytes memory result) = address(token).call(data);
        if (success != valid || (success && keccak256(result) != keccak256(abi.encode(true)))) {
            unexpectedResult = true;
            return false;
        }
        return success;
    }
}

/// forge-config: default.invariant.runs = 256
/// forge-config: default.invariant.depth = 64
contract ChangelogTokenInvariantTest is TokenTestBase {
    ChangelogToken private token;
    ChangelogTokenHandler private handler;
    address[4] private actors;

    function setUp() public {
        token = new ChangelogToken();
        actors = [address(this), ALICE, BOB, SPENDER];
        handler = new ChangelogTokenHandler(token, actors);

        // Make both finite and unlimited delegated spending reachable on the first step.
        handler.transfer(0, 1, SUPPLY / 10);
        handler.transfer(0, 2, SUPPLY / 2);
        handler.approve(1, 3, SUPPLY / 20, 0);
        handler.approve(2, 3, type(uint256).max, 0);
    }

    // Foundry should only mutate the token through the handler.
    function targetContracts() public view returns (address[] memory targets) {
        targets = new address[](1);
        targets[0] = address(handler);
    }

    function invariant_fixedSupplyAndExactBalances() public view {
        assert(!handler.unexpectedResult());
        uint256 sum;
        for (uint256 i; i < actors.length; ++i) {
            uint256 balance = token.balanceOf(actors[i]);
            assert(balance == handler.expectedBalance(actors[i]));
            sum += balance;
        }
        assert(token.balanceOf(address(0)) == 0);
        assert(token.totalSupply() == SUPPLY);
        assert(sum == SUPPLY);
    }

    function invariant_allowancesMatchEachOwnerAndSpender() public view {
        assert(!handler.unexpectedResult());
        for (uint256 i; i < actors.length; ++i) {
            for (uint256 j; j < actors.length; ++j) {
                address owner = actors[i];
                address spender = actors[j];
                assert(token.allowance(owner, spender) == handler.expectedAllowance(owner, spender));
            }
        }
    }
}
