;; CivicBuild - Community-Driven Neighborhood Development Priorities
;; Channels community input into neighborhood development priorities
;; and local infrastructure project rankings.

;; ============================================================
;; CONSTANTS
;; ============================================================

(define-constant CONTRACT-OWNER tx-sender)

(define-constant ERR-NOT-AUTHORIZED        (err u100))
(define-constant ERR-NOT-FOUND             (err u101))
(define-constant ERR-ALREADY-EXISTS        (err u102))
(define-constant ERR-INVALID-INPUT         (err u103))
(define-constant ERR-VOTING-CLOSED         (err u104))
(define-constant ERR-VOTING-OPEN           (err u105))
(define-constant ERR-ALREADY-VOTED         (err u106))
(define-constant ERR-NOT-REGISTERED        (err u107))
(define-constant ERR-ALREADY-REGISTERED    (err u108))
(define-constant ERR-INSUFFICIENT-WEIGHT   (err u109))
(define-constant ERR-PROJECT-INACTIVE      (err u110))
(define-constant ERR-BUDGET-EXCEEDED       (err u111))
(define-constant ERR-MILESTONE-NOT-FOUND   (err u112))
(define-constant ERR-MILESTONE-COMPLETE    (err u113))

;; Project status codes
(define-constant STATUS-PROPOSED   u1)
(define-constant STATUS-ACTIVE     u2)
(define-constant STATUS-FUNDED     u3)
(define-constant STATUS-COMPLETED  u4)
(define-constant STATUS-REJECTED   u5)

;; Category codes
(define-constant CAT-ROADS        u1)
(define-constant CAT-PARKS        u2)
(define-constant CAT-UTILITIES    u3)
(define-constant CAT-SAFETY       u4)
(define-constant CAT-EDUCATION    u5)
(define-constant CAT-ENVIRONMENT  u6)
(define-constant CAT-TRANSIT      u7)
(define-constant CAT-OTHER        u8)

;; Governance parameters
(define-constant MAX-VOTE-WEIGHT        u100)
(define-constant BASE-VOTE-WEIGHT       u10)
(define-constant PROPOSAL-THRESHOLD     u5)    ;; min endorsements to become active
(define-constant VOTING-PERIOD-BLOCKS   u1440) ;; ~10 days at ~10min/block
(define-constant MAX-PROJECTS-PER-ROUND u20)
(define-constant MAX-MILESTONES         u10)

;; ============================================================
;; DATA VARS
;; ============================================================

(define-data-var next-project-id   uint u1)
(define-data-var next-round-id     uint u1)
(define-data-var next-comment-id   uint u1)
(define-data-var total-residents   uint u0)
(define-data-var governance-paused bool false)

;; ============================================================
;; DATA MAPS
;; ============================================================

;; Resident registry - tracks registered community members
(define-map residents
  { address: principal }
  {
    registered-at:   uint,   ;; block height at registration
    vote-weight:     uint,   ;; accumulated weight (1-100)
    proposals-made:  uint,
    votes-cast:      uint,
    reputation:      uint,   ;; 0-1000, increases with participation
    neighborhood:    (string-ascii 32),
    active:          bool
  }
)

;; Projects proposed by residents
(define-map projects
  { project-id: uint }
  {
    proposer:        principal,
    name:            (string-ascii 64),
    description:     (string-ascii 512),
    category:        uint,
    neighborhood:    (string-ascii 32),
    estimated-cost:  uint,   ;; in microSTX
    status:          uint,
    endorsements:    uint,
    total-votes:     uint,   ;; sum of weighted support votes
    vote-count:      uint,   ;; number of unique voters
    created-at:      uint,   ;; block height
    round-id:        uint,   ;; 0 = not yet in a round
    funded-amount:   uint,
    priority-score:  uint    ;; computed ranking score
  }
)

;; Voting rounds - periodic ranking sessions
(define-map rounds
  { round-id: uint }
  {
    name:            (string-ascii 64),
    neighborhood:    (string-ascii 32),
    start-block:     uint,
    end-block:       uint,
    budget:          uint,   ;; total budget in microSTX
    allocated:       uint,   ;; amount allocated so far
    project-count:   uint,
    finalized:       bool,
    top-project-id:  uint    ;; winning project id (0 if not finalized)
  }
)

;; Maps rounds to their projects
(define-map round-projects
  { round-id: uint, project-id: uint }
  { included: bool }
)

;; Per-project vote record per voter
(define-map project-votes
  { project-id: uint, voter: principal }
  {
    weight:    uint,
    voted-at:  uint,
    support:   bool   ;; true = support, false = oppose
  }
)

;; Endorsements before a project reaches the threshold
(define-map endorsements
  { project-id: uint, endorser: principal }
  { endorsed-at: uint }
)

;; Project milestones for funded projects
(define-map milestones
  { project-id: uint, milestone-id: uint }
  {
    description:  (string-ascii 256),
    target-block: uint,
    completed:    bool,
    completed-at: uint,
    payout:       uint   ;; microSTX released upon completion
  }
)

(define-map project-milestone-count
  { project-id: uint }
  { count: uint }
)

;; Community comments on projects
(define-map comments
  { comment-id: uint }
  {
    project-id:  uint,
    author:      principal,
    content:     (string-ascii 280),
    posted-at:   uint,
    upvotes:     uint
  }
)

(define-map comment-upvotes
  { comment-id: uint, voter: principal }
  { voted: bool }
)

(define-map project-comment-count
  { project-id: uint }
  { count: uint }
)

;; ============================================================
;; PRIVATE HELPERS
;; ============================================================

(define-private (is-owner)
  (is-eq tx-sender CONTRACT-OWNER)
)

(define-private (is-registered (addr principal))
  (match (map-get? residents { address: addr })
    res (get active res)
    false
  )
)

(define-private (get-vote-weight (addr principal))
  (match (map-get? residents { address: addr })
    res (get vote-weight res)
    u0
  )
)

;; priority-score = (total-votes * 10) + (vote-count * 5) + (endorsements * 2)
;; A light cost adjustment reduces score slightly for very expensive projects.
(define-private (compute-priority-score
  (total-votes      uint)
  (vote-count       uint)
  (endorsement-count uint)
  (estimated-cost   uint)
)
  (let (
    (base-score (+
      (* total-votes u10)
      (* vote-count u5)
      (* endorsement-count u2)
    ))
    (cost-divisor (if (> estimated-cost u0) (/ estimated-cost u1000000) u1))
    (cost-penalty (if (> cost-divisor u0) (/ base-score cost-divisor) u0))
  )
    (if (> base-score cost-penalty)
      (- base-score (/ cost-penalty u100))
      base-score
    )
  )
)

(define-private (increment-proposals (addr principal))
  (match (map-get? residents { address: addr })
    res (map-set residents { address: addr }
          (merge res {
            proposals-made: (+ (get proposals-made res) u1),
            reputation:     (+ (get reputation res) u5)
          })
        )
    false
  )
)

(define-private (increment-votes (addr principal))
  (match (map-get? residents { address: addr })
    res (map-set residents { address: addr }
          (merge res {
            votes-cast: (+ (get votes-cast res) u1),
            reputation: (+ (get reputation res) u2)
          })
        )
    false
  )
)

(define-private (valid-category (cat uint))
  (and (>= cat u1) (<= cat u8))
)

;; ============================================================
;; RESIDENT REGISTRATION
;; ============================================================

;; Register as a community member
(define-public (register-resident (neighborhood (string-ascii 32)))
  (begin
    (asserts! (not (var-get governance-paused)) ERR-NOT-AUTHORIZED)
    (asserts! (> (len neighborhood) u0) ERR-INVALID-INPUT)
    (asserts! (is-none (map-get? residents { address: tx-sender })) ERR-ALREADY-REGISTERED)
    (map-set residents { address: tx-sender }
      {
        registered-at:  stacks-block-height,
        vote-weight:    BASE-VOTE-WEIGHT,
        proposals-made: u0,
        votes-cast:     u0,
        reputation:     u0,
        neighborhood:   neighborhood,
        active:         true
      }
    )
    (var-set total-residents (+ (var-get total-residents) u1))
    (ok true)
  )
)

;; Update neighborhood affiliation
(define-public (update-neighborhood (neighborhood (string-ascii 32)))
  (begin
    (asserts! (is-registered tx-sender) ERR-NOT-REGISTERED)
    (asserts! (> (len neighborhood) u0) ERR-INVALID-INPUT)
    (match (map-get? residents { address: tx-sender })
      res (begin
        (map-set residents { address: tx-sender }
          (merge res { neighborhood: neighborhood })
        )
        (ok true)
      )
      ERR-NOT-FOUND
    )
  )
)

;; Admin: set a resident's vote weight (e.g. for verified local stakeholders)
(define-public (set-vote-weight (resident principal) (weight uint))
  (begin
    (asserts! (is-owner) ERR-NOT-AUTHORIZED)
    (asserts! (is-registered resident) ERR-NOT-REGISTERED)
    (asserts! (and (>= weight u1) (<= weight MAX-VOTE-WEIGHT)) ERR-INVALID-INPUT)
    (match (map-get? residents { address: resident })
      res (begin
        (map-set residents { address: resident }
          (merge res { vote-weight: weight })
        )
        (ok true)
      )
      ERR-NOT-FOUND
    )
  )
)

;; Admin: deactivate a resident
(define-public (deactivate-resident (resident principal))
  (begin
    (asserts! (is-owner) ERR-NOT-AUTHORIZED)
    (match (map-get? residents { address: resident })
      res (begin
        (map-set residents { address: resident }
          (merge res { active: false })
        )
        (ok true)
      )
      ERR-NOT-FOUND
    )
  )
)

;; Admin: boost reputation for exceptional contributions
(define-public (grant-reputation (resident principal) (amount uint))
  (begin
    (asserts! (is-owner) ERR-NOT-AUTHORIZED)
    (asserts! (is-registered resident) ERR-NOT-REGISTERED)
    (match (map-get? residents { address: resident })
      res (begin
        (map-set residents { address: resident }
          (merge res { reputation: (+ (get reputation res) amount) })
        )
        (ok true)
      )
      ERR-NOT-FOUND
    )
  )
)

;; ============================================================
;; PROJECT PROPOSALS
;; ============================================================

;; Propose a new infrastructure or development project
(define-public (propose-project
  (name           (string-ascii 64))
  (description    (string-ascii 512))
  (category       uint)
  (neighborhood   (string-ascii 32))
  (estimated-cost uint)
)
  (let (
    (pid (var-get next-project-id))
  )
    (asserts! (not (var-get governance-paused)) ERR-NOT-AUTHORIZED)
    (asserts! (is-registered tx-sender) ERR-NOT-REGISTERED)
    (asserts! (> (len name) u0) ERR-INVALID-INPUT)
    (asserts! (> (len description) u0) ERR-INVALID-INPUT)
    (asserts! (valid-category category) ERR-INVALID-INPUT)
    (asserts! (> (len neighborhood) u0) ERR-INVALID-INPUT)
    (asserts! (> estimated-cost u0) ERR-INVALID-INPUT)
    (map-set projects { project-id: pid }
      {
        proposer:        tx-sender,
        name:            name,
        description:     description,
        category:        category,
        neighborhood:    neighborhood,
        estimated-cost:  estimated-cost,
        status:          STATUS-PROPOSED,
        endorsements:    u0,
        total-votes:     u0,
        vote-count:      u0,
        created-at:      stacks-block-height,
        round-id:        u0,
        funded-amount:   u0,
        priority-score:  u0
      }
    )
    (map-set project-milestone-count { project-id: pid } { count: u0 })
    (map-set project-comment-count   { project-id: pid } { count: u0 })
    (var-set next-project-id (+ pid u1))
    (increment-proposals tx-sender)
    (ok pid)
  )
)

;; Endorse a proposed project to push it past the activation threshold
(define-public (endorse-project (project-id uint))
  (let (
    (proj (unwrap! (map-get? projects { project-id: project-id }) ERR-NOT-FOUND))
  )
    (asserts! (is-registered tx-sender) ERR-NOT-REGISTERED)
    (asserts! (is-eq (get status proj) STATUS-PROPOSED) ERR-PROJECT-INACTIVE)
    (asserts! (is-none (map-get? endorsements { project-id: project-id, endorser: tx-sender })) ERR-ALREADY-VOTED)
    (asserts! (not (is-eq (get proposer proj) tx-sender)) ERR-NOT-AUTHORIZED)
    (map-set endorsements
      { project-id: project-id, endorser: tx-sender }
      { endorsed-at: stacks-block-height }
    )
    (let (
      (new-endorsements (+ (get endorsements proj) u1))
      (new-status (if (>= new-endorsements PROPOSAL-THRESHOLD)
                    STATUS-ACTIVE
                    STATUS-PROPOSED))
    )
      (map-set projects { project-id: project-id }
        (merge proj {
          endorsements: new-endorsements,
          status:       new-status
        })
      )
      (ok new-status)
    )
  )
)

;; Update a project proposal (only proposer, only while still in PROPOSED status)
(define-public (update-project
  (project-id     uint)
  (description    (string-ascii 512))
  (estimated-cost uint)
)
  (let (
    (proj (unwrap! (map-get? projects { project-id: project-id }) ERR-NOT-FOUND))
  )
    (asserts! (is-eq tx-sender (get proposer proj)) ERR-NOT-AUTHORIZED)
    (asserts! (is-eq (get status proj) STATUS-PROPOSED) ERR-PROJECT-INACTIVE)
    (asserts! (> (len description) u0) ERR-INVALID-INPUT)
    (asserts! (> estimated-cost u0) ERR-INVALID-INPUT)
    (map-set projects { project-id: project-id }
      (merge proj {
        description:    description,
        estimated-cost: estimated-cost
      })
    )
    (ok true)
  )
)

;; Admin: reject a project
(define-public (reject-project (project-id uint))
  (let (
    (proj (unwrap! (map-get? projects { project-id: project-id }) ERR-NOT-FOUND))
  )
    (asserts! (is-owner) ERR-NOT-AUTHORIZED)
    (asserts! (not (is-eq (get status proj) STATUS-COMPLETED)) ERR-PROJECT-INACTIVE)
    (map-set projects { project-id: project-id }
      (merge proj { status: STATUS-REJECTED })
    )
    (ok true)
  )
)

;; ============================================================
;; VOTING ROUNDS
;; ============================================================

;; Admin: create a new voting round
(define-public (create-round
  (name         (string-ascii 64))
  (neighborhood (string-ascii 32))
  (start-block  uint)
  (duration     uint)
  (budget       uint)
)
  (let (
    (rid (var-get next-round-id))
  )
    (asserts! (is-owner) ERR-NOT-AUTHORIZED)
    (asserts! (> (len name) u0) ERR-INVALID-INPUT)
    (asserts! (>= start-block stacks-block-height) ERR-INVALID-INPUT)
    (asserts! (> duration u0) ERR-INVALID-INPUT)
    (asserts! (> budget u0) ERR-INVALID-INPUT)
    (map-set rounds { round-id: rid }
      {
        name:           name,
        neighborhood:   neighborhood,
        start-block:    start-block,
        end-block:      (+ start-block duration),
        budget:         budget,
        allocated:      u0,
        project-count:  u0,
        finalized:      false,
        top-project-id: u0
      }
    )
    (var-set next-round-id (+ rid u1))
    (ok rid)
  )
)

;; Admin: add an active project to a round (before voting starts)
(define-public (add-project-to-round (round-id uint) (project-id uint))
  (let (
    (round (unwrap! (map-get? rounds { round-id: round-id }) ERR-NOT-FOUND))
    (proj  (unwrap! (map-get? projects { project-id: project-id }) ERR-NOT-FOUND))
  )
    (asserts! (is-owner) ERR-NOT-AUTHORIZED)
    (asserts! (not (get finalized round)) ERR-VOTING-CLOSED)
    (asserts! (< stacks-block-height (get start-block round)) ERR-VOTING-OPEN)
    (asserts! (is-eq (get status proj) STATUS-ACTIVE) ERR-PROJECT-INACTIVE)
    (asserts! (< (get project-count round) MAX-PROJECTS-PER-ROUND) ERR-INVALID-INPUT)
    (asserts! (is-none (map-get? round-projects { round-id: round-id, project-id: project-id })) ERR-ALREADY-EXISTS)
    (asserts! (<= (get estimated-cost proj) (- (get budget round) (get allocated round))) ERR-BUDGET-EXCEEDED)
    (map-set round-projects
      { round-id: round-id, project-id: project-id }
      { included: true }
    )
    (map-set projects { project-id: project-id }
      (merge proj { round-id: round-id })
    )
    (map-set rounds { round-id: round-id }
      (merge round { project-count: (+ (get project-count round) u1) })
    )
    (ok true)
  )
)

;; Cast a weighted vote for or against a project in an active round
(define-public (vote (round-id uint) (project-id uint) (support bool))
  (let (
    (round  (unwrap! (map-get? rounds { round-id: round-id }) ERR-NOT-FOUND))
    (proj   (unwrap! (map-get? projects { project-id: project-id }) ERR-NOT-FOUND))
    (weight (get-vote-weight tx-sender))
  )
    (asserts! (not (var-get governance-paused)) ERR-NOT-AUTHORIZED)
    (asserts! (is-registered tx-sender) ERR-NOT-REGISTERED)
    (asserts! (>= stacks-block-height (get start-block round)) ERR-VOTING-CLOSED)
    (asserts! (<= stacks-block-height (get end-block round)) ERR-VOTING-CLOSED)
    (asserts! (not (get finalized round)) ERR-VOTING-CLOSED)
    (asserts! (is-some (map-get? round-projects { round-id: round-id, project-id: project-id })) ERR-NOT-FOUND)
    (asserts! (is-none (map-get? project-votes { project-id: project-id, voter: tx-sender })) ERR-ALREADY-VOTED)
    (asserts! (> weight u0) ERR-INSUFFICIENT-WEIGHT)
    (map-set project-votes
      { project-id: project-id, voter: tx-sender }
      { weight: weight, voted-at: stacks-block-height, support: support }
    )
    (let (
      (new-total (if support
                   (+ (get total-votes proj) weight)
                   (if (>= (get total-votes proj) weight)
                     (- (get total-votes proj) weight)
                     u0)))
      (new-count (+ (get vote-count proj) u1))
    )
      (map-set projects { project-id: project-id }
        (merge proj {
          total-votes:    new-total,
          vote-count:     new-count,
          priority-score: (compute-priority-score
                            new-total
                            new-count
                            (get endorsements proj)
                            (get estimated-cost proj))
        })
      )
    )
    (increment-votes tx-sender)
    (ok true)
  )
)

;; Admin: finalize a round after voting ends and designate the winning project
(define-public (finalize-round (round-id uint) (winning-project-id uint))
  (let (
    (round (unwrap! (map-get? rounds { round-id: round-id }) ERR-NOT-FOUND))
    (proj  (unwrap! (map-get? projects { project-id: winning-project-id }) ERR-NOT-FOUND))
  )
    (asserts! (is-owner) ERR-NOT-AUTHORIZED)
    (asserts! (not (get finalized round)) ERR-VOTING-CLOSED)
    (asserts! (> stacks-block-height (get end-block round)) ERR-VOTING-OPEN)
    (asserts! (is-some (map-get? round-projects { round-id: round-id, project-id: winning-project-id })) ERR-NOT-FOUND)
    (map-set projects { project-id: winning-project-id }
      (merge proj {
        status:        STATUS-FUNDED,
        funded-amount: (get estimated-cost proj)
      })
    )
    (map-set rounds { round-id: round-id }
      (merge round {
        finalized:      true,
        top-project-id: winning-project-id,
        allocated:      (+ (get allocated round) (get estimated-cost proj))
      })
    )
    (ok true)
  )
)

;; ============================================================
;; MILESTONES
;; ============================================================

;; Add a completion milestone to a funded project
(define-public (add-milestone
  (project-id   uint)
  (description  (string-ascii 256))
  (target-block uint)
  (payout       uint)
)
  (let (
    (proj (unwrap! (map-get? projects { project-id: project-id }) ERR-NOT-FOUND))
    (mc   (unwrap! (map-get? project-milestone-count { project-id: project-id }) ERR-NOT-FOUND))
    (mid  (get count mc))
  )
    (asserts! (or (is-owner) (is-eq tx-sender (get proposer proj))) ERR-NOT-AUTHORIZED)
    (asserts! (is-eq (get status proj) STATUS-FUNDED) ERR-PROJECT-INACTIVE)
    (asserts! (< mid MAX-MILESTONES) ERR-INVALID-INPUT)
    (asserts! (> (len description) u0) ERR-INVALID-INPUT)
    (asserts! (> target-block stacks-block-height) ERR-INVALID-INPUT)
    (asserts! (> payout u0) ERR-INVALID-INPUT)
    (map-set milestones
      { project-id: project-id, milestone-id: mid }
      {
        description:  description,
        target-block: target-block,
        completed:    false,
        completed-at: u0,
        payout:       payout
      }
    )
    (map-set project-milestone-count
      { project-id: project-id }
      { count: (+ mid u1) }
    )
    (ok mid)
  )
)

;; Admin: mark a milestone as completed (verified off-chain before calling)
(define-public (complete-milestone (project-id uint) (milestone-id uint))
  (let (
    (proj (unwrap! (map-get? projects { project-id: project-id }) ERR-NOT-FOUND))
    (ms   (unwrap! (map-get? milestones { project-id: project-id, milestone-id: milestone-id }) ERR-MILESTONE-NOT-FOUND))
  )
    (asserts! (is-owner) ERR-NOT-AUTHORIZED)
    (asserts! (is-eq (get status proj) STATUS-FUNDED) ERR-PROJECT-INACTIVE)
    (asserts! (not (get completed ms)) ERR-MILESTONE-COMPLETE)
    (map-set milestones
      { project-id: project-id, milestone-id: milestone-id }
      (merge ms {
        completed:    true,
        completed-at: stacks-block-height
      })
    )
    (ok true)
  )
)

;; Admin: mark an entire project as fully completed
(define-public (complete-project (project-id uint))
  (let (
    (proj (unwrap! (map-get? projects { project-id: project-id }) ERR-NOT-FOUND))
  )
    (asserts! (is-owner) ERR-NOT-AUTHORIZED)
    (asserts! (is-eq (get status proj) STATUS-FUNDED) ERR-PROJECT-INACTIVE)
    (map-set projects { project-id: project-id }
      (merge proj { status: STATUS-COMPLETED })
    )
    (ok true)
  )
)

;; ============================================================
;; COMMUNITY COMMENTS
;; ============================================================

;; Post a comment on a project (up to 280 chars)
(define-public (post-comment (project-id uint) (content (string-ascii 280)))
  (let (
    (cid (var-get next-comment-id))
    (cc  (unwrap! (map-get? project-comment-count { project-id: project-id }) ERR-NOT-FOUND))
  )
    (asserts! (not (var-get governance-paused)) ERR-NOT-AUTHORIZED)
    (asserts! (is-registered tx-sender) ERR-NOT-REGISTERED)
    (asserts! (is-some (map-get? projects { project-id: project-id })) ERR-NOT-FOUND)
    (asserts! (> (len content) u0) ERR-INVALID-INPUT)
    (map-set comments { comment-id: cid }
      {
        project-id: project-id,
        author:     tx-sender,
        content:    content,
        posted-at:  stacks-block-height,
        upvotes:    u0
      }
    )
    (map-set project-comment-count
      { project-id: project-id }
      { count: (+ (get count cc) u1) }
    )
    (var-set next-comment-id (+ cid u1))
    (ok cid)
  )
)

;; Upvote a community comment (once per resident, not own comment)
(define-public (upvote-comment (comment-id uint))
  (let (
    (c (unwrap! (map-get? comments { comment-id: comment-id }) ERR-NOT-FOUND))
  )
    (asserts! (is-registered tx-sender) ERR-NOT-REGISTERED)
    (asserts! (is-none (map-get? comment-upvotes { comment-id: comment-id, voter: tx-sender })) ERR-ALREADY-VOTED)
    (asserts! (not (is-eq (get author c) tx-sender)) ERR-NOT-AUTHORIZED)
    (map-set comment-upvotes
      { comment-id: comment-id, voter: tx-sender }
      { voted: true }
    )
    (map-set comments { comment-id: comment-id }
      (merge c { upvotes: (+ (get upvotes c) u1) })
    )
    (ok true)
  )
)

;; ============================================================
;; ADMIN CONTROLS
;; ============================================================

;; Pause or unpause all governance actions
(define-public (set-paused (paused bool))
  (begin
    (asserts! (is-owner) ERR-NOT-AUTHORIZED)
    (var-set governance-paused paused)
    (ok true)
  )
)

;; ============================================================
;; READ-ONLY FUNCTIONS
;; ============================================================

(define-read-only (get-resident (addr principal))
  (map-get? residents { address: addr })
)

(define-read-only (get-project (project-id uint))
  (map-get? projects { project-id: project-id })
)

(define-read-only (get-round (round-id uint))
  (map-get? rounds { round-id: round-id })
)

(define-read-only (get-project-vote (project-id uint) (voter principal))
  (map-get? project-votes { project-id: project-id, voter: voter })
)

(define-read-only (get-endorsement (project-id uint) (endorser principal))
  (map-get? endorsements { project-id: project-id, endorser: endorser })
)

(define-read-only (get-milestone (project-id uint) (milestone-id uint))
  (map-get? milestones { project-id: project-id, milestone-id: milestone-id })
)

(define-read-only (get-milestone-count (project-id uint))
  (map-get? project-milestone-count { project-id: project-id })
)

(define-read-only (get-comment (comment-id uint))
  (map-get? comments { comment-id: comment-id })
)

(define-read-only (get-comment-count (project-id uint))
  (map-get? project-comment-count { project-id: project-id })
)

(define-read-only (is-project-in-round (round-id uint) (project-id uint))
  (is-some (map-get? round-projects { round-id: round-id, project-id: project-id }))
)

(define-read-only (get-next-project-id)
  (ok (var-get next-project-id))
)

(define-read-only (get-next-round-id)
  (ok (var-get next-round-id))
)

(define-read-only (get-total-residents)
  (ok (var-get total-residents))
)

(define-read-only (get-governance-status)
  (ok {
    paused:          (var-get governance-paused),
    total-residents: (var-get total-residents),
    next-project-id: (var-get next-project-id),
    next-round-id:   (var-get next-round-id),
    current-block:   stacks-block-height
  })
)

(define-read-only (get-project-priority (project-id uint))
  (match (map-get? projects { project-id: project-id })
    proj (ok (get priority-score proj))
    ERR-NOT-FOUND
  )
)

;; Check if a voting round is currently open
(define-read-only (is-round-active (round-id uint))
  (match (map-get? rounds { round-id: round-id })
    round (ok (and
      (>= stacks-block-height (get start-block round))
      (<= stacks-block-height (get end-block round))
      (not (get finalized round))
    ))
    ERR-NOT-FOUND
  )
)

;; Return blocks remaining until the end of a round (0 if ended)
(define-read-only (get-round-blocks-remaining (round-id uint))
  (match (map-get? rounds { round-id: round-id })
    round (if (> (get end-block round) stacks-block-height)
      (ok (- (get end-block round) stacks-block-height))
      (ok u0)
    )
    ERR-NOT-FOUND
  )
)

;; Check whether a comment has been upvoted by a given principal
(define-read-only (has-upvoted-comment (comment-id uint) (voter principal))
  (is-some (map-get? comment-upvotes { comment-id: comment-id, voter: voter }))
)
