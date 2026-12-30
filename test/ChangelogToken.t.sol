// SPDX-License-Identifier: MIT
pragma solidity 0.8.26;

import {ChangelogToken} from "../src/ChangelogToken.sol";
import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {IERC20Errors} from "@openzeppelin/contracts/interfaces/draft-IERC6093.sol";
import {TokenTestBase, Vm} from "./TokenTestBase.sol";

contract ChangelogTokenTest is TokenTestBase {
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

    function test_walletDeploymentCreditsOnlyTheNewDeployer() public {
        vm.prank(ALICE);
        ChangelogToken created = new ChangelogToken();

        assert(created.totalSupply() == SUPPLY);
        assert(created.balanceOf(ALICE) == SUPPLY);
        assert(created.balanceOf(address(this)) == 0);
        assert(created.balanceOf(address(created)) == 0);
        assert(created.balanceOf(address(0)) == 0);
    }

    function test_constructorRejectsMintToZero() public {
        vm.expectRevert(abi.encodeWithSelector(IERC20Errors.ERC20InvalidReceiver.selector, address(0)));
        vm.prank(address(0));
        new ChangelogToken();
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

    function test_zeroTransferFromWithoutFundsOrApprovalStillEmitsTransfer() public {
        vm.expectEmit(address(token));
        emit IERC20.Transfer(ALICE, BOB, 0);
        vm.prank(SPENDER);
        assert(token.transferFrom(ALICE, BOB, 0));
        assert(token.allowance(ALICE, SPENDER) == 0);
        assert(token.balanceOf(ALICE) == 0);
        assert(token.balanceOf(BOB) == 0);
        assert(token.totalSupply() == SUPPLY);
    }

    function test_delegatedSelfTransferSpendsAllowanceExactlyOnce() public {
        assert(token.approve(SPENDER, 1));
        vm.expectEmit(address(token));
        emit IERC20.Transfer(address(this), address(this), 1);
        vm.prank(SPENDER);
        assert(token.transferFrom(address(this), address(this), 1));
        assert(token.allowance(address(this), SPENDER) == 0);
        assert(token.balanceOf(address(this)) == SUPPLY);

        vm.expectRevert(abi.encodeWithSelector(IERC20Errors.ERC20InsufficientAllowance.selector, SPENDER, 0, 1));
        vm.prank(SPENDER);
        token.transferFrom(address(this), SPENDER, 1);
        assert(token.balanceOf(SPENDER) == 0);
    }

    function test_overdrawCannotBypassBalanceCheckBySendingToSelf() public {
        vm.expectRevert(
            abi.encodeWithSelector(IERC20Errors.ERC20InsufficientBalance.selector, address(this), SUPPLY, SUPPLY + 1)
        );
        token.transfer(address(this), SUPPLY + 1);
        vm.expectRevert(
            abi.encodeWithSelector(
                IERC20Errors.ERC20InsufficientBalance.selector, address(this), SUPPLY, type(uint256).max
            )
        );
        token.transfer(ALICE, type(uint256).max);
        assert(token.balanceOf(address(this)) == SUPPLY);
        assert(token.balanceOf(ALICE) == 0);
        assert(token.totalSupply() == SUPPLY);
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

    /// forge-config: default.fuzz.runs = 1000
    function testFuzz_splitSpendingRoundTripDoesNotRestoreAllowance(uint256 amountSeed, uint256 splitSeed) public {
        uint256 amount = 2 + amountSeed % (SUPPLY - 1);
        uint256 first = 1 + splitSeed % (amount - 1);
        assert(token.approve(SPENDER, amount));
        vm.prank(SPENDER);
        assert(token.transferFrom(address(this), ALICE, first));
        assert(token.balanceOf(ALICE) == first);
        assert(token.allowance(address(this), SPENDER) == amount - first);

        vm.prank(SPENDER);
        assert(token.transferFrom(address(this), ALICE, amount - first));
        assert(token.balanceOf(ALICE) == amount);
        assert(token.balanceOf(address(this)) == SUPPLY - amount);
        assert(token.allowance(address(this), SPENDER) == 0);

        vm.expectEmit(address(token));
        emit IERC20.Transfer(ALICE, address(this), amount);
        vm.prank(ALICE);
        assert(token.transfer(address(this), amount));
        vm.expectRevert(abi.encodeWithSelector(IERC20Errors.ERC20InsufficientAllowance.selector, SPENDER, 0, 1));
        vm.prank(SPENDER);
        token.transferFrom(address(this), ALICE, 1);
        assert(token.balanceOf(ALICE) == 0);
        assert(token.balanceOf(address(this)) == SUPPLY);
        assert(token.totalSupply() == SUPPLY);
    }

    /// forge-config: default.fuzz.runs = 1000
    function testFuzz_oneUnitShortCanRetryAfterTopUp(uint256 seed) public {
        uint256 available = seed % SUPPLY;
        uint256 requested = available + 1;
        assert(token.transfer(ALICE, available));
        vm.prank(ALICE);
        assert(token.approve(SPENDER, requested));

        bytes memory reason =
            abi.encodeWithSelector(IERC20Errors.ERC20InsufficientBalance.selector, ALICE, available, requested);
        vm.expectRevert(reason);
        vm.prank(ALICE);
        token.transfer(BOB, requested);
        vm.expectRevert(reason);
        vm.prank(SPENDER);
        token.transferFrom(ALICE, BOB, requested);
        assert(token.balanceOf(ALICE) == available);
        assert(token.balanceOf(BOB) == 0);
        assert(token.allowance(ALICE, SPENDER) == requested);

        assert(token.transfer(ALICE, 1));
        vm.prank(SPENDER);
        assert(token.transferFrom(ALICE, BOB, requested));
        assert(token.balanceOf(ALICE) == 0);
        assert(token.balanceOf(BOB) == requested);
        assert(token.allowance(ALICE, SPENDER) == 0);
        assert(token.balanceOf(address(this)) == SUPPLY - requested);
        assert(token.totalSupply() == SUPPLY);
    }

    function test_largestFiniteApprovalBeforeFundingIsDebitedForFullSupply() public {
        uint256 limit = type(uint256).max - 1;
        vm.prank(ALICE);
        assert(token.approve(SPENDER, limit));
        assert(token.transfer(ALICE, SUPPLY));
        vm.prank(SPENDER);
        assert(token.transferFrom(ALICE, BOB, SUPPLY));
        assert(token.allowance(ALICE, SPENDER) == limit - SUPPLY);
        assert(token.balanceOf(ALICE) == 0);
        assert(token.balanceOf(BOB) == SUPPLY);
        assert(token.totalSupply() == SUPPLY);
    }

    function test_replacingApprovalPreservesOtherSpenderLimits() public {
        assert(token.approve(SPENDER, type(uint256).max));
        assert(token.approve(BOB, 7));
        vm.expectEmit(address(token));
        emit IERC20.Approval(address(this), SPENDER, 2);
        assert(token.approve(SPENDER, 2));
        vm.expectRevert(abi.encodeWithSelector(IERC20Errors.ERC20InsufficientAllowance.selector, SPENDER, 2, 3));
        vm.prank(SPENDER);
        token.transferFrom(address(this), ALICE, 3);
        assert(token.allowance(address(this), SPENDER) == 2);
        assert(token.allowance(address(this), BOB) == 7);
        assert(token.balanceOf(address(this)) == SUPPLY);
        assert(token.balanceOf(ALICE) == 0);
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

    function test_zeroSenderCannotMintByTransferOrApprove() public {
        vm.expectRevert(abi.encodeWithSelector(IERC20Errors.ERC20InvalidSender.selector, address(0)));
        vm.prank(address(0));
        token.transfer(ALICE, 1);
        vm.expectRevert(abi.encodeWithSelector(IERC20Errors.ERC20InvalidApprover.selector, address(0)));
        vm.prank(address(0));
        token.approve(SPENDER, 1);
        assert(token.allowance(address(0), SPENDER) == 0);
        assert(token.balanceOf(ALICE) == 0);
        assert(token.totalSupply() == SUPPLY);
    }

    function test_transferFromToZeroCannotBurnOrConsumeAllowance() public {
        assert(token.approve(SPENDER, SUPPLY));
        vm.expectRevert(abi.encodeWithSelector(IERC20Errors.ERC20InvalidReceiver.selector, address(0)));
        vm.prank(SPENDER);
        token.transferFrom(address(this), address(0), SUPPLY);
        assert(token.allowance(address(this), SPENDER) == SUPPLY);
        assert(token.balanceOf(address(this)) == SUPPLY);
        assert(token.balanceOf(address(0)) == 0);
        assert(token.totalSupply() == SUPPLY);
    }

    function test_deployerCannotMintAgain() public {
        (bool success,) = address(token).call(abi.encodeWithSignature("mint(address,uint256)", ALICE, 1));
        assert(!success);
        assert(token.balanceOf(ALICE) == 0);
        assert(token.totalSupply() == SUPPLY);
    }

    function test_holderAndApprovedSpenderCannotChangeSupply() public {
        assert(token.transfer(ALICE, SUPPLY));
        vm.prank(ALICE);
        assert(token.approve(SPENDER, 1));

        vm.prank(ALICE);
        (bool minted,) = address(token).call(abi.encodeWithSignature("mint(address,uint256)", ALICE, 1));
        assert(!minted);
        vm.prank(ALICE);
        (bool burned,) = address(token).call(abi.encodeWithSignature("burn(uint256)", 1));
        assert(!burned);
        vm.prank(SPENDER);
        (bool burnedFrom,) = address(token).call(abi.encodeWithSignature("burnFrom(address,uint256)", ALICE, 1));
        assert(!burnedFrom);

        assert(token.totalSupply() == SUPPLY);
        assert(token.balanceOf(ALICE) == SUPPLY);
        assert(token.allowance(ALICE, SPENDER) == 1);
    }
}
