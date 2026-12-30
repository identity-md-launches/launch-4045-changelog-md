# Changelog.MD (CHANGELOG)

[ChangelogToken](src/ChangelogToken.sol) is a fixed-supply ERC-20. Its constructor mints
all 1,000,000,000 tokens to the immediate deployer (`msg.sender`) in one
`Transfer` event from the zero address. The token has no transfer fees, owner,
pause, blacklist, upgrade path, or public mint or burn functions.

## Deployment

| Parameter | Value |
| --- | --- |
| Launch network | Ethereum mainnet, chain ID 1 |
| Contract | `src/ChangelogToken.sol:ChangelogToken` |
| Constructor arguments | `[]` |
| ETH value | 0 |
| Name and symbol | `Changelog.MD` and `CHANGELOG` |
| Decimals | 18 |
| Supply in base units | `1000000000000000000000000000` (10²⁷) |

The constructor scales `WHOLE_TOKENS` by the ERC-20 decimal precision.
It requires no external addresses, library linking or initialization calls.
Deploying directly from a wallet would give that wallet the entire supply.

For this launch, IdentityMD's factory deploys the token and handles distribution.
The factory sends 10% to the swarm distributor, allocates 80% to the CHANGELOG/IMD
pool and forwards the remainder to `0xbb85c1b7540d9e7b56f7a595fc1ff7dd07cb0823`.
The launch service handles the manifest, opening price and pool settings.
The 1.25% pool fee applies to swaps. Token transfers deliver the full amount.

## After launch

The launch operator should verify the deployed bytecode, the single mint to
the factory and the distribution transfers. There are no token settings to
configure or admin keys to maintain. Holders control their balances and
spender approvals. An allowance of `type(uint256).max` stays in effect until
changed. Use limited approvals and revoke unused allowances with `approve(spender, 0)`.
No administrator can reverse a mistaken transfer.

## Local checks

Run from the repository root with Foundry and Solidity 0.8.26 installed.
The compiler targets Cancun with 200 optimizer runs and `bytecode_hash = "none"`.
The required OpenZeppelin Contracts 5.4.0 sources and their
[MIT license](lib/openzeppelin-contracts/LICENSE) are vendored under
`lib/openzeppelin-contracts/`. The tests need no RPC, keys or package downloads.

```sh
forge build
FOUNDRY_FUZZ_SEED=0x0ad2c3c0756a738007916934d55b13d3b6ad3425573ecddb3f9e0a413c52c6b1 forge test
forge fmt --check
```

The [tests](test/ChangelogToken.t.sol) check the CREATE2 mint, metadata,
distribution and claims, balance conservation, allowance accounting and
reverts. The distribution test models token transfers locally. The launch
verifier handles integration with the actual pool implementation. Independent
security review remains a release step.
