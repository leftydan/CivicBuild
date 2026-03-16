# CivicBuild

CivicBuild is a Stacks blockchain smart contract that channels community input into neighborhood development priorities and local infrastructure project rankings. Registered residents propose projects, gather peer endorsements, cast weighted votes during structured rounds, and track funded work through on-chain milestones — creating a transparent, accountable pipeline from community idea to completed infrastructure.

---

## Table of Contents

- [Features](#features)
- [Architecture Overview](#architecture-overview)
- [Project Lifecycle](#project-lifecycle)
- [Governance Parameters](#governance-parameters)
- [Project Categories](#project-categories)
- [Project Statuses](#project-statuses)
- [Contract Functions](#contract-functions)
  - [Resident Registration](#resident-registration)
  - [Project Proposals](#project-proposals)
  - [Voting Rounds](#voting-rounds)
  - [Milestones](#milestones)
  - [Community Comments](#community-comments)
  - [Admin Controls](#admin-controls)
  - [Read-Only Functions](#read-only-functions)
- [Error Codes](#error-codes)
- [Priority Score Formula](#priority-score-formula)
- [Installation](#installation)
- [Running Tests](#running-tests)
- [Deployment](#deployment)
- [Security Considerations](#security-considerations)
- [License](#license)

---

## Features

- **Resident Registry** — Community members register with a neighborhood affiliation and receive a base vote weight. Participation increases a reputation score over time.
- **Project Proposals** — Registered residents submit infrastructure or development projects with a category, neighborhood tag, and estimated cost in microSTX.
- **Peer Endorsements** — Projects must collect a configurable minimum number of endorsements from other residents before becoming eligible for a voting round.
- **Weighted Voting** — Votes carry individual weight (1–100). The contract owner can grant higher weights to verified local stakeholders.
- **Voting Rounds** — The contract owner schedules periodic, budget-bounded rounds. Up to 20 active projects compete per round.
- **Priority Scoring** — An on-chain formula ranks projects by weighted votes, unique voter count, endorsements, and estimated cost, producing a comparable priority score for every project.
- **Milestone Tracking** — Funded projects are broken into up to 10 verifiable milestones, each with a target block height and an associated microSTX payout amount.
- **Community Comments** — Residents can post up to 280-character comments on any project and upvote comments from other residents.
- **Governance Pause** — The contract owner can suspend all governance actions in an emergency.

---

## Architecture Overview

```
Residents
   |
   |-- register-resident()
   |-- propose-project()       --> Projects (STATUS-PROPOSED)
                                       |
                                       |-- endorse-project() x N  --> STATUS-ACTIVE
                                                                          |
                              Rounds <-- add-project-to-round()           |
                                |                                          |
                                |-- vote()                                 |
                                |-- finalize-round()           --> STATUS-FUNDED
                                                                          |
                                                               Milestones |
                                                                          |
                                                               complete-project() --> STATUS-COMPLETED
```

---

## Project Lifecycle

| Stage | Status Code | Description |
|---|---|---|
| Proposed | `u1` | Newly submitted; awaiting endorsements |
| Active | `u2` | Endorsement threshold met; eligible for rounds |
| Funded | `u3` | Won a voting round; milestones being tracked |
| Completed | `u4` | All work verified; project closed |
| Rejected | `u5` | Removed by contract owner |

A project advances from **Proposed** to **Active** automatically once it accumulates the required number of endorsements (`PROPOSAL-THRESHOLD = 5`). From **Active**, the contract owner places it into a voting round. The highest-scoring project in a finalized round moves to **Funded**.

---

## Governance Parameters

| Constant | Value | Description |
|---|---|---|
| `BASE-VOTE-WEIGHT` | `10` | Default weight assigned at registration |
| `MAX-VOTE-WEIGHT` | `100` | Maximum weight any resident may hold |
| `PROPOSAL-THRESHOLD` | `5` | Endorsements required to activate a project |
| `VOTING-PERIOD-BLOCKS` | `1440` | Suggested round length (~10 days at ~10 min/block) |
| `MAX-PROJECTS-PER-ROUND` | `20` | Projects allowed in a single round |
| `MAX-MILESTONES` | `10` | Milestones allowed per funded project |

---

## Project Categories

| Code | Category |
|---|---|
| `u1` | Roads |
| `u2` | Parks |
| `u3` | Utilities |
| `u4` | Safety |
| `u5` | Education |
| `u6` | Environment |
| `u7` | Transit |
| `u8` | Other |

---

## Project Statuses

| Code | Label |
|---|---|
| `u1` | Proposed |
| `u2` | Active |
| `u3` | Funded |
| `u4` | Completed |
| `u5` | Rejected |

---

## Contract Functions

### Resident Registration

---

#### `register-resident`

Registers the transaction sender as a community member with a base vote weight of `10`.

**Access:** Any unregistered principal (governance must not be paused)

**Parameters:**

| Name | Type | Description |
|---|---|---|
| `neighborhood` | `string-ascii 32` | The neighborhood name the resident belongs to |

**Returns:** `(ok true)` on success

**Errors:** `ERR-NOT-AUTHORIZED` (paused), `ERR-INVALID-INPUT` (empty string), `ERR-ALREADY-REGISTERED`

---

#### `update-neighborhood`

Updates the calling resident's neighborhood affiliation.

**Access:** Registered residents only

**Parameters:**

| Name | Type | Description |
|---|---|---|
| `neighborhood` | `string-ascii 32` | New neighborhood name |

**Returns:** `(ok true)` on success

**Errors:** `ERR-NOT-REGISTERED`, `ERR-INVALID-INPUT`, `ERR-NOT-FOUND`

---

#### `set-vote-weight`

Sets the vote weight for a specific resident. Used to grant elevated weight to verified local stakeholders.

**Access:** Contract owner only

**Parameters:**

| Name | Type | Description |
|---|---|---|
| `resident` | `principal` | Address of the resident to update |
| `weight` | `uint` | New vote weight (1–100) |

**Returns:** `(ok true)` on success

**Errors:** `ERR-NOT-AUTHORIZED`, `ERR-NOT-REGISTERED`, `ERR-INVALID-INPUT`, `ERR-NOT-FOUND`

---

#### `deactivate-resident`

Deactivates a resident, preventing them from voting, proposing, or commenting.

**Access:** Contract owner only

**Parameters:**

| Name | Type | Description |
|---|---|---|
| `resident` | `principal` | Address of the resident to deactivate |

**Returns:** `(ok true)` on success

**Errors:** `ERR-NOT-AUTHORIZED`, `ERR-NOT-FOUND`

---

#### `grant-reputation`

Adds reputation points to a resident to recognize exceptional community contributions.

**Access:** Contract owner only

**Parameters:**

| Name | Type | Description |
|---|---|---|
| `resident` | `principal` | Recipient address |
| `amount` | `uint` | Reputation points to add |

**Returns:** `(ok true)` on success

**Errors:** `ERR-NOT-AUTHORIZED`, `ERR-NOT-REGISTERED`, `ERR-NOT-FOUND`

---

### Project Proposals

---

#### `propose-project`

Submits a new neighborhood development or infrastructure project. The project starts in `STATUS-PROPOSED` and must gather endorsements before entering a voting round.

**Access:** Registered residents (governance must not be paused)

**Parameters:**

| Name | Type | Description |
|---|---|---|
| `name` | `string-ascii 64` | Short project name |
| `description` | `string-ascii 512` | Detailed project description |
| `category` | `uint` | Category code (1–8, see Project Categories) |
| `neighborhood` | `string-ascii 32` | Target neighborhood |
| `estimated-cost` | `uint` | Estimated cost in microSTX (must be > 0) |

**Returns:** `(ok uint)` — the new project ID

**Errors:** `ERR-NOT-AUTHORIZED`, `ERR-NOT-REGISTERED`, `ERR-INVALID-INPUT`

---

#### `endorse-project`

Adds an endorsement to a proposed project. Once a project reaches `PROPOSAL-THRESHOLD` endorsements it automatically transitions to `STATUS-ACTIVE`. A proposer cannot endorse their own project.

**Access:** Registered residents (cannot be the project proposer)

**Parameters:**

| Name | Type | Description |
|---|---|---|
| `project-id` | `uint` | ID of the project to endorse |

**Returns:** `(ok uint)` — the new status code after endorsement

**Errors:** `ERR-NOT-REGISTERED`, `ERR-NOT-FOUND`, `ERR-PROJECT-INACTIVE`, `ERR-ALREADY-VOTED`, `ERR-NOT-AUTHORIZED`

---

#### `update-project`

Updates the description and estimated cost of a project still in `STATUS-PROPOSED`. Only the original proposer may edit.

**Access:** Project proposer only, while project is in `STATUS-PROPOSED`

**Parameters:**

| Name | Type | Description |
|---|---|---|
| `project-id` | `uint` | ID of the project to update |
| `description` | `string-ascii 512` | New description |
| `estimated-cost` | `uint` | Revised cost estimate in microSTX |

**Returns:** `(ok true)` on success

**Errors:** `ERR-NOT-AUTHORIZED`, `ERR-NOT-FOUND`, `ERR-PROJECT-INACTIVE`, `ERR-INVALID-INPUT`

---

#### `reject-project`

Marks a project as rejected. Cannot be called on a completed project.

**Access:** Contract owner only

**Parameters:**

| Name | Type | Description |
|---|---|---|
| `project-id` | `uint` | ID of the project to reject |

**Returns:** `(ok true)` on success

**Errors:** `ERR-NOT-AUTHORIZED`, `ERR-NOT-FOUND`, `ERR-PROJECT-INACTIVE`

---

### Voting Rounds

---

#### `create-round`

Creates a new voting round with a defined time window and budget cap.

**Access:** Contract owner only

**Parameters:**

| Name | Type | Description |
|---|---|---|
| `name` | `string-ascii 64` | Human-readable round name |
| `neighborhood` | `string-ascii 32` | Neighborhood this round targets |
| `start-block` | `uint` | Block height at which voting opens (must be >= current block) |
| `duration` | `uint` | Number of blocks the round lasts |
| `budget` | `uint` | Total microSTX budget available for this round |

**Returns:** `(ok uint)` — the new round ID

**Errors:** `ERR-NOT-AUTHORIZED`, `ERR-INVALID-INPUT`

---

#### `add-project-to-round`

Adds an active project to an upcoming round. Must be called before the round's start block. The project's estimated cost must fit within the remaining round budget.

**Access:** Contract owner only

**Parameters:**

| Name | Type | Description |
|---|---|---|
| `round-id` | `uint` | Target round ID |
| `project-id` | `uint` | ID of the active project to include |

**Returns:** `(ok true)` on success

**Errors:** `ERR-NOT-AUTHORIZED`, `ERR-NOT-FOUND`, `ERR-VOTING-CLOSED`, `ERR-VOTING-OPEN`, `ERR-PROJECT-INACTIVE`, `ERR-INVALID-INPUT`, `ERR-ALREADY-EXISTS`, `ERR-BUDGET-EXCEEDED`

---

#### `vote`

Casts a weighted vote in support of or opposition to a project within an active round. Each resident may vote once per project. Opposing votes subtract the voter's weight from the project's total; total votes cannot go below zero.

**Access:** Registered residents (governance must not be paused; round must be open)

**Parameters:**

| Name | Type | Description |
|---|---|---|
| `round-id` | `uint` | ID of the open voting round |
| `project-id` | `uint` | ID of the project to vote on |
| `support` | `bool` | `true` to support, `false` to oppose |

**Returns:** `(ok true)` on success

**Errors:** `ERR-NOT-AUTHORIZED`, `ERR-NOT-REGISTERED`, `ERR-NOT-FOUND`, `ERR-VOTING-CLOSED`, `ERR-ALREADY-VOTED`, `ERR-INSUFFICIENT-WEIGHT`

---

#### `finalize-round`

Closes a round after its end block has passed and designates the winning project. The winning project is moved to `STATUS-FUNDED` with its estimated cost recorded as the funded amount.

**Access:** Contract owner only

**Parameters:**

| Name | Type | Description |
|---|---|---|
| `round-id` | `uint` | ID of the ended round |
| `winning-project-id` | `uint` | Project ID of the round winner |

**Returns:** `(ok true)` on success

**Errors:** `ERR-NOT-AUTHORIZED`, `ERR-NOT-FOUND`, `ERR-VOTING-CLOSED`, `ERR-VOTING-OPEN`

---

### Milestones

---

#### `add-milestone`

Adds a verifiable milestone to a funded project. Each milestone specifies a target completion block and a microSTX payout amount. A project may have at most `MAX-MILESTONES` (10) milestones.

**Access:** Contract owner or project proposer (project must be in `STATUS-FUNDED`)

**Parameters:**

| Name | Type | Description |
|---|---|---|
| `project-id` | `uint` | ID of the funded project |
| `description` | `string-ascii 256` | What must be achieved at this milestone |
| `target-block` | `uint` | Block height by which this milestone should be completed (must be in the future) |
| `payout` | `uint` | microSTX amount released upon completion |

**Returns:** `(ok uint)` — the new milestone ID

**Errors:** `ERR-NOT-AUTHORIZED`, `ERR-NOT-FOUND`, `ERR-PROJECT-INACTIVE`, `ERR-INVALID-INPUT`

---

#### `complete-milestone`

Marks a specific milestone as completed. Off-chain verification should be performed before calling this function. Records the completion block height.

**Access:** Contract owner only

**Parameters:**

| Name | Type | Description |
|---|---|---|
| `project-id` | `uint` | ID of the funded project |
| `milestone-id` | `uint` | ID of the milestone to complete |

**Returns:** `(ok true)` on success

**Errors:** `ERR-NOT-AUTHORIZED`, `ERR-NOT-FOUND`, `ERR-PROJECT-INACTIVE`, `ERR-MILESTONE-NOT-FOUND`, `ERR-MILESTONE-COMPLETE`

---

#### `complete-project`

Marks an entire funded project as fully completed, transitioning its status to `STATUS-COMPLETED`.

**Access:** Contract owner only

**Parameters:**

| Name | Type | Description |
|---|---|---|
| `project-id` | `uint` | ID of the funded project |

**Returns:** `(ok true)` on success

**Errors:** `ERR-NOT-AUTHORIZED`, `ERR-NOT-FOUND`, `ERR-PROJECT-INACTIVE`

---

### Community Comments

---

#### `post-comment`

Posts a public comment (up to 280 characters) on a project. Increments the project's comment counter.

**Access:** Registered residents (governance must not be paused)

**Parameters:**

| Name | Type | Description |
|---|---|---|
| `project-id` | `uint` | ID of the project being commented on |
| `content` | `string-ascii 280` | Comment text |

**Returns:** `(ok uint)` — the new comment ID

**Errors:** `ERR-NOT-AUTHORIZED`, `ERR-NOT-REGISTERED`, `ERR-NOT-FOUND`, `ERR-INVALID-INPUT`

---

#### `upvote-comment`

Upvotes a comment written by another resident. Each resident may upvote a given comment only once and cannot upvote their own comments.

**Access:** Registered residents (cannot be the comment author)

**Parameters:**

| Name | Type | Description |
|---|---|---|
| `comment-id` | `uint` | ID of the comment to upvote |

**Returns:** `(ok true)` on success

**Errors:** `ERR-NOT-REGISTERED`, `ERR-NOT-FOUND`, `ERR-ALREADY-VOTED`, `ERR-NOT-AUTHORIZED`

---

### Admin Controls

---

#### `set-paused`

Pauses or resumes all governance actions (registration, proposals, voting, and comments). Read-only queries are unaffected.

**Access:** Contract owner only

**Parameters:**

| Name | Type | Description |
|---|---|---|
| `paused` | `bool` | `true` to pause, `false` to resume |

**Returns:** `(ok true)` on success

**Errors:** `ERR-NOT-AUTHORIZED`

---

### Read-Only Functions

| Function | Parameters | Returns | Description |
|---|---|---|---|
| `get-resident` | `addr: principal` | `resident` tuple or `none` | Full resident record for an address |
| `get-project` | `project-id: uint` | `project` tuple or `none` | Full project record |
| `get-round` | `round-id: uint` | `round` tuple or `none` | Full voting round record |
| `get-project-vote` | `project-id: uint`, `voter: principal` | `vote` tuple or `none` | Vote record for a specific voter on a project |
| `get-endorsement` | `project-id: uint`, `endorser: principal` | `endorsement` tuple or `none` | Whether a given address has endorsed a project |
| `get-milestone` | `project-id: uint`, `milestone-id: uint` | `milestone` tuple or `none` | A single milestone record |
| `get-milestone-count` | `project-id: uint` | `count` tuple or `none` | Number of milestones for a project |
| `get-comment` | `comment-id: uint` | `comment` tuple or `none` | Full comment record |
| `get-comment-count` | `project-id: uint` | `count` tuple or `none` | Number of comments on a project |
| `is-project-in-round` | `round-id: uint`, `project-id: uint` | `bool` | Whether a project is included in a round |
| `get-next-project-id` | — | `(ok uint)` | Next project ID to be assigned |
| `get-next-round-id` | — | `(ok uint)` | Next round ID to be assigned |
| `get-total-residents` | — | `(ok uint)` | Total number of registered residents |
| `get-governance-status` | — | `(ok {...})` | Snapshot of paused state, resident count, IDs, and current block |
| `get-project-priority` | `project-id: uint` | `(ok uint)` or `ERR-NOT-FOUND` | Computed priority score for a project |
| `is-round-active` | `round-id: uint` | `(ok bool)` or `ERR-NOT-FOUND` | Whether a round is currently open for voting |
| `get-round-blocks-remaining` | `round-id: uint` | `(ok uint)` or `ERR-NOT-FOUND` | Blocks left until round closes (0 if ended) |
| `has-upvoted-comment` | `comment-id: uint`, `voter: principal` | `bool` | Whether a voter has upvoted a specific comment |

---

## Error Codes

| Code | Constant | Description |
|---|---|---|
| `u100` | `ERR-NOT-AUTHORIZED` | Caller lacks permission for this action |
| `u101` | `ERR-NOT-FOUND` | Requested record does not exist |
| `u102` | `ERR-ALREADY-EXISTS` | Record already exists (e.g., duplicate round entry) |
| `u103` | `ERR-INVALID-INPUT` | A parameter value is out of range or empty |
| `u104` | `ERR-VOTING-CLOSED` | Round has ended or is already finalized |
| `u105` | `ERR-VOTING-OPEN` | Action requires the round to not have started yet |
| `u106` | `ERR-ALREADY-VOTED` | Caller has already voted or endorsed on this item |
| `u107` | `ERR-NOT-REGISTERED` | Caller is not a registered resident |
| `u108` | `ERR-ALREADY-REGISTERED` | Address is already registered as a resident |
| `u109` | `ERR-INSUFFICIENT-WEIGHT` | Resident has a vote weight of zero |
| `u110` | `ERR-PROJECT-INACTIVE` | Project status does not allow this action |
| `u111` | `ERR-BUDGET-EXCEEDED` | Project cost exceeds remaining round budget |
| `u112` | `ERR-MILESTONE-NOT-FOUND` | Milestone record does not exist |
| `u113` | `ERR-MILESTONE-COMPLETE` | Milestone has already been marked complete |

---

## Priority Score Formula

Every project receives an on-chain priority score recalculated after each vote:

```
base-score = (total-votes * 10) + (vote-count * 5) + (endorsements * 2)

cost-divisor = estimated-cost / 1,000,000   (or 1 if cost is 0)
cost-penalty  = base-score / cost-divisor
adjusted-penalty = cost-penalty / 100

priority-score = base-score - adjusted-penalty
               (capped at base-score if penalty would exceed it)
```

- `total-votes` is the net sum of weighted votes (support votes add weight; opposition votes subtract weight, floor 0).
- `vote-count` counts unique voters regardless of direction.
- The cost adjustment produces a small discount for expensive projects, encouraging cost-conscious proposals.

---

## Installation

### Prerequisites

- [Clarinet](https://github.com/hirosystems/clarinet) v2.x or later
- [Node.js](https://nodejs.org/) v18+ (for Clarinet's test runner)
- [Git](https://git-scm.com/)

### Install Clarinet

**macOS (Homebrew):**

```bash
brew install clarinet
```

**Linux / WSL (prebuilt binary):**

```bash
curl -L https://github.com/hirosystems/clarinet/releases/latest/download/clarinet-linux-x64.tar.gz | tar -xz
sudo mv clarinet /usr/local/bin
```

**Verify:**

```bash
clarinet --version
```

### Clone and Initialize the Project

```bash
git clone <repository-url>
cd civicbuild
```

If setting up from scratch:

```bash
clarinet new civicbuild
cd civicbuild
```

Place the contract file at:

```
contracts/civic-build.clar
```

Register it in `Clarinet.toml`:

```toml
[contracts.civic-build]
path = "contracts/civic-build.clar"
clarity_version = 2
epoch = "2.5"
```

### Install Dependencies

```bash
npm install
```

---

## Running Tests

Start the Clarinet console to interact with the contract manually:

```bash
clarinet console
```

Run the automated test suite:

```bash
clarinet test
```

Run a specific test file:

```bash
clarinet test tests/civic-build_test.ts
```

Check the contract for syntax and semantic errors:

```bash
clarinet check
```

### Example Console Walkthrough

```clarity
;; Register two residents
(contract-call? .civic-build register-resident "downtown")
;; => (ok true)

;; Propose a project
(contract-call? .civic-build propose-project
  "Repave Main Street"
  "Full resurfacing of Main Street between 1st and 5th Ave."
  u1
  "downtown"
  u5000000000)
;; => (ok u1)

;; Query the project
(contract-call? .civic-build get-project u1)

;; Check governance status
(contract-call? .civic-build get-governance-status)
```

---

## Deployment

### Testnet Deployment

1. **Configure your account.** Add your testnet private key to `settings/Testnet.toml` or use the Stacks CLI:

```toml
[accounts.deployer]
mnemonic = "your twenty four word mnemonic phrase here ..."
```

2. **Fund the account.** Request STX from the [Stacks testnet faucet](https://explorer.hiro.so/sandbox/faucet?chain=testnet).

3. **Deploy:**

```bash
clarinet deployments apply --testnet
```

Or use the Stacks CLI directly:

```bash
stx deploy_contract contracts/civic-build.clar civic-build \
  --testnet \
  --privateKey <your-private-key>
```

4. **Verify deployment** by searching for the contract address on the [Stacks testnet explorer](https://explorer.hiro.so/?chain=testnet).

### Mainnet Deployment

1. Ensure all tests pass and the contract has been audited.

2. Update `settings/Mainnet.toml` with your mainnet deployer key.

3. Confirm you have sufficient STX to cover the deployment fee.

4. Deploy:

```bash
clarinet deployments apply --mainnet
```

5. Record the deployed contract address. All subsequent calls must reference this address.

### Post-Deployment Checklist

- [ ] Confirm `CONTRACT-OWNER` is set to the intended deployer address.
- [ ] Call `register-resident` for the initial admin-operated accounts if needed.
- [ ] Create the first voting round with `create-round`.
- [ ] Verify `get-governance-status` returns the expected initial state.
- [ ] Confirm `governance-paused` is `false` before announcing the contract to residents.

---

## Security Considerations

- **Owner privilege.** The contract owner controls vote weights, round creation, finalization, milestone completion, and the governance pause switch. Deploy from a multisig or hardware-wallet-controlled address in production.
- **Off-chain milestone verification.** `complete-milestone` does not verify real-world conditions on-chain. A governance process or oracle integration should confirm milestone completion before calling this function.
- **Budget accounting.** The `allocated` field in a round is updated only when the round is finalized, not when projects are added. Project costs are checked against the remaining budget at addition time to prevent overcommitment.
- **Vote weight zero.** A resident whose vote weight has been set to zero cannot vote (`ERR-INSUFFICIENT-WEIGHT`). Deactivated residents are also excluded from all actions.
- **No STX transfers.** The current contract tracks costs and payouts as data values only. Any actual fund disbursement must be handled by an accompanying treasury contract or off-chain process.
- **Governance pause.** The pause mechanism blocks registration, proposals, voting, and comments but does not affect read-only queries, allowing the community to inspect state at any time.

---

## License

This project is released under the [MIT License](LICENSE).