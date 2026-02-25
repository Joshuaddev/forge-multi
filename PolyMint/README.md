# PolyMint — `forge-multi`

> A Clarity-native multi-token standard inspired by ERC1155 — supporting fungible, non-fungible, and capped token types in a single contract, managed by `token-forge`.

---

## Overview

**PolyMint** brings the power of the multi-token standard to Clarity. A single deployed `token-forge` contract can host an unlimited number of distinct token types — each with its own supply cap, fungibility flag, metadata URI, and freeze state. This eliminates the need to deploy a separate contract per token, making it ideal for gaming inventories, NFT collections with mixed asset types, loyalty point systems, or any project requiring multiple co-existing tokens.

---

## Contract: `token-forge`

### Actor Roles

| Actor | Capabilities |
|---|---|
| **Any Principal** | Create new token types |
| **Token Creator** | Mint to any address, freeze their token type |
| **Token Holder** | Burn, transfer, approve operators |
| **Approved Operator** | Transfer on behalf of the owner (all-token or per-token) |
| **Public** | Read-only balance, supply, and approval queries |

---

## Key Features

- **Multi-Token Registry** — Any wallet can call `create-token-type` to register a new token with a URI, optional supply cap, and a fungibility flag. Each type gets a unique auto-incremented `token-id`.
- **Capped & Uncapped Supply** — Creators choose whether their token has a hard `max-supply` (e.g. an NFT edition of 1000) or is uncapped (e.g. a fungible points token).
- **Fungible & Non-Fungible in One Contract** — The `fungible` boolean on each token type lets the UI and integrators distinguish between FT-style and NFT-style tokens sharing the same contract.
- **Dual Approval System** — Mirrors ERC1155's two-tier approval model:
  - `set-approval-for-all` — grants an operator access to ALL of the caller's token types.
  - `approve-token` — grants an operator a specific allowance for one token type only.
- **Batch Transfer** — `batch-transfer` accepts a list of `{token-id, amount}` tuples and executes all transfers atomically via `fold`. If any single transfer fails, the entire batch reverts.
- **Freeze Mechanism** — Creators can permanently freeze a token type, blocking all future mints, burns, and transfers — useful for finalizing limited editions.
- **Circulating Supply Tracking** — `get-circulating-supply` returns `total-minted - total-burned` for any token type in real time.

---

## Public Functions

```clarity
;; Token type management
(create-token-type  uri max-supply fungible)   ;; returns new token-id
(freeze-token       token-id)                  ;; creator only, irreversible

;; Minting & burning
(mint   token-id to amount)                    ;; creator only
(burn   token-id amount)                       ;; holder only

;; Transfers
(transfer        token-id from to amount)
(batch-transfer  from to entries)              ;; entries: (list 10 {token-id, amount})

;; Approvals
(set-approval-for-all  operator approved)      ;; all token types
(approve-token         operator token-id allowance)  ;; single token type
```

## Read-Only Functions

```clarity
(get-token-type         token-id)
(balance-of             account token-id)
(is-approved-operator   owner operator)
(get-token-allowance    owner operator token-id)
(get-circulating-supply token-id)
(get-stats)                                    ;; total types & total transfers
```

---

## How It Works — End-to-End Flow

```
1. Alice calls create-token-type with a metadata URI, max-supply=1000, fungible=false.
   → token-id 1 is registered. Alice is its creator.

2. Bob calls create-token-type with no max-supply cap, fungible=true.
   → token-id 2 is registered. Bob is its creator.

3. Alice mints 500 of token-id 1 to Carol's wallet.

4. Bob mints 10000 of token-id 2 to Dave's wallet.

5. Carol approves an NFT marketplace contract as operator via set-approval-for-all.
   → The marketplace can now transfer any of Carol's tokens on her behalf.

6. The marketplace calls batch-transfer with:
     entries: [{token-id: 1, amount: 5}, {token-id: 2, amount: 200}]
   → Both transfers execute atomically in a single transaction.

7. Alice calls freeze-token on token-id 1 — no further minting or transfers possible.
```

---

## Batch Transfer Format

Unlike ERC1155's two separate arrays, `token-forge` uses a cleaner tuple-list approach that avoids array-length mismatch bugs entirely:

```clarity
(batch-transfer
  'SP1OWNER...          ;; from
  'SP2RECIPIENT...      ;; to
  (list
    { token-id: u1, amount: u5 }
    { token-id: u3, amount: u100 }
    { token-id: u7, amount: u1 }
  )
)
```

---

## Error Codes

| Code | Meaning |
|---|---|
| `u100` | Not authorized |
| `u101` | Invalid input / supply cap exceeded |
| `u102` | Token type not found |
| `u103` | Token type already exists |
| `u104` | Insufficient balance |
| `u105` | Cannot approve self |
| `u106` | Operator not approved |
| `u108` | Token type is frozen |

---

## Getting Started

```bash
# Clone the repo
git clone https://github.com/your-handle/forge-multi
cd forge-multi

# Deploy locally with Clarinet
clarinet integrate

# Run tests
clarinet test
```

---

## Design Notes

- **No `zip` or `let*`** — The contract is written in strict Clarity idioms. Batch operations use a `fold` over a list of typed tuples rather than parallel arrays, avoiding the need for `zip`.
- **Nested `let` for sequential bindings** — All dependent variable bindings use nested `let` blocks, as Clarity evaluates `let` bindings in parallel scope.
- **Atomic batch reverts** — The `fold` in `batch-transfer` short-circuits on the first failed `debit`, rolling back the entire transaction.

---