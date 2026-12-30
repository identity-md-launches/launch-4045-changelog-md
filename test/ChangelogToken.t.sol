// SPDX-License-Identifier: MIT
pragma solidity 0.8.26;

import {ChangelogToken} from "../src/ChangelogToken.sol";
import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {IERC20Errors} from "@openzeppelin/contracts/interfaces/draft-IERC6093.sol";

// Only the Foundry cheatcodes used by this suite.
interface Vm {
    struct Log {
        bytes32[] topics;
        bytes data;
        address emitter;
    }

    function recordLogs() external;
    function getRecordedLogs() external returns (Log[] memory);
    function expectEmit(address emitter) external;
    function expectRevert(bytes calldata reason) external;
    function prank(address caller) external;
}

contract ChangelogTokenTest {
    Vm private constant vm = Vm(address(uint160(uint256(keccak256("hevm cheat code")))));
    uint256 private constant SUPPLY = 1e27;
    address private constant ALICE = address(0xA11CE);
    address private constant BOB = address(0xB0B);
    address private constant SPENDER = address(0x5EED);

    ChangelogToken private token;

    function setUp() public {
        token = new ChangelogToken();
    }

    function test_metadataAndSupply() public view {
        assert(keccak256(bytes(token.name())) == keccak256("Changelog.MD"));
        assert(keccak256(bytes(token.symbol())) == keccak256("CHANGELOG"));
        assert(token.decimals() == 18);
        assert(token.totalSupply() == SUPPLY);
        assert(token.balanceOf(address(this)) == SUPPLY);
    }

    function test_create2EmitsOneMintToDeployingContract() public {
        vm.recordLogs();
        ChangelogToken created = new ChangelogToken{salt: keccak256("Changelog.MD")}();
        Vm.Log[] memory logs = vm.getRecordedLogs();

        assert(logs.length == 1);
        assert(logs[0].emitter == address(created));
        assert(logs[0].topics.length == 3);
        assert(logs[0].topics[0] == IERC20.Transfer.selector);
        assert(logs[0].topics[1] == bytes32(0));
        assert(logs[0].topics[2] == bytes32(uint256(uint160(address(this)))));
        assert(abi.decode(logs[0].data, (uint256)) == SUPPLY);
        assert(created.balanceOf(address(this)) == SUPPLY);
        assert(created.totalSupply() == SUPPLY);
    }

    function test_launchDistributionAndClaimTransferExactAmounts() public {
        address distributor = address(0xD157);
        address poolManager = address(0xB001);
        uint256 share = SUPPLY / 10;
        assert(token.transfer(distributor, share));
        assert(token.transfer(poolManager, 8 * share));
        assert(token.transfer(ALICE, share));
        assert(token.balanceOf(address(this)) == 0);
        assert(token.balanceOf(distributor) == share);
        assert(token.balanceOf(poolManager) == 8 * share);
        assert(token.balanceOf(ALICE) == share);

        vm.prank(distributor);
        assert(token.transfer(BOB, share));
        assert(token.balanceOf(distributor) == 0);
        assert(token.balanceOf(BOB) == share);
        assert(token.totalSupply() == SUPPLY);
    }

    function test_zeroAndSelfTransfersPreserveBalances() public {
        vm.expectEmit(address(token));
        emit IERC20.Transfer(address(this), ALICE, 0);
        assert(token.transfer(ALICE, 0));
        assert(token.transfer(address(this), SUPPLY));
        assert(token.balanceOf(address(this)) == SUPPLY);
        assert(token.balanceOf(ALICE) == 0);
    }

    function testFuzz_transfersConserveSupplyAndConsumeAllowance(uint256 funding, uint256 spending) public {
        uint256 amount = funding % (SUPPLY + 1);
        uint256 spent = spending % (amount + 1);
        assert(token.transfer(ALICE, amount));

        vm.expectEmit(address(token));
        emit IERC20.Approval(ALICE, SPENDER, amount);
        vm.prank(ALICE);
        assert(token.approve(SPENDER, amount));

        vm.expectEmit(address(token));
        emit IERC20.Transfer(ALICE, BOB, spent);
        vm.prank(SPENDER);
        assert(token.transferFrom(ALICE, BOB, spent));
        assert(token.allowance(ALICE, SPENDER) == amount - spent);
        assert(token.balanceOf(address(this)) == SUPPLY - amount);
        assert(token.balanceOf(ALICE) == amount - spent);
        assert(token.balanceOf(BOB) == spent);
        assert(token.totalSupply() == SUPPLY);
    }

    function test_maxAllowanceRemainsUntilRevoked() public {
        assert(token.approve(SPENDER, type(uint256).max));
        vm.prank(SPENDER);
        assert(token.transferFrom(address(this), BOB, 1));
        assert(token.allowance(address(this), SPENDER) == type(uint256).max);
        assert(token.approve(SPENDER, 0));

        vm.expectRevert(abi.encodeWithSelector(IERC20Errors.ERC20InsufficientAllowance.selector, SPENDER, 0, 1));
        vm.prank(SPENDER);
        token.transferFrom(address(this), BOB, 1);
        assert(token.balanceOf(BOB) == 1);
    }

    function test_deployerCannotSpendHolderBalanceWithoutApproval() public {
        assert(token.transfer(ALICE, SUPPLY));
        vm.expectRevert(abi.encodeWithSelector(IERC20Errors.ERC20InsufficientAllowance.selector, address(this), 0, 1));
        token.transferFrom(ALICE, address(this), 1);
        assert(token.balanceOf(ALICE) == SUPPLY);
        assert(token.balanceOf(address(this)) == 0);
    }

    function testFuzz_oneUnitOverAllowanceRevertsEvenWithEnoughBalance(uint256 input) public {
        uint256 approved = input % SUPPLY;
        assert(token.approve(SPENDER, approved));
        vm.expectRevert(
            abi.encodeWithSelector(IERC20Errors.ERC20InsufficientAllowance.selector, SPENDER, approved, approved + 1)
        );
        vm.prank(SPENDER);
        token.transferFrom(address(this), ALICE, approved + 1);
        assert(token.allowance(address(this), SPENDER) == approved);
        assert(token.balanceOf(address(this)) == SUPPLY);
        assert(token.balanceOf(ALICE) == 0);
    }

    function test_insufficientBalanceRollsBackAllowance() public {
        assert(token.approve(SPENDER, SUPPLY + 1));
        vm.expectRevert(
            abi.encodeWithSelector(IERC20Errors.ERC20InsufficientBalance.selector, address(this), SUPPLY, SUPPLY + 1)
        );
        vm.prank(SPENDER);
        token.transferFrom(address(this), ALICE, SUPPLY + 1);
        assert(token.allowance(address(this), SPENDER) == SUPPLY + 1);
        assert(token.balanceOf(address(this)) == SUPPLY);
        assert(token.balanceOf(ALICE) == 0);
    }

    function test_rejectsZeroRecipientAndSpender() public {
        vm.expectRevert(abi.encodeWithSelector(IERC20Errors.ERC20InvalidReceiver.selector, address(0)));
        token.transfer(address(0), 1);
        vm.expectRevert(abi.encodeWithSelector(IERC20Errors.ERC20InvalidSpender.selector, address(0)));
        token.approve(address(0), 1);
        assert(token.balanceOf(address(this)) == SUPPLY);
        assert(token.totalSupply() == SUPPLY);
    }

    function test_deployerCannotMintAgain() public {
        (bool success,) = address(token).call(abi.encodeWithSignature("mint(address,uint256)", ALICE, 1));
        assert(!success);
        assert(token.balanceOf(ALICE) == 0);
        assert(token.totalSupply() == SUPPLY);
    }
}
