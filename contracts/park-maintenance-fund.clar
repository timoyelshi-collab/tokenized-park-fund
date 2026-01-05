;; Tokenized Public Park Maintenance Fund Smart Contract
;; A decentralized system for community-driven park maintenance funding

;; Constants
(define-constant contract-owner tx-sender)
(define-constant err-owner-only (err u100))
(define-constant err-not-found (err u101))
(define-constant err-already-exists (err u102))
(define-constant err-invalid-amount (err u103))
(define-constant err-insufficient-funds (err u104))
(define-constant err-invalid-park (err u105))
(define-constant err-unauthorized (err u106))
(define-constant err-goal-reached (err u107))
(define-constant err-below-minimum (err u108))

;; Minimum contribution threshold (1 STX)
(define-constant minimum-contribution u1000000)

;; Reputation point multiplier (1 point per 0.1 STX)
(define-constant reputation-multiplier u100000)

;; Perk tier thresholds (in reputation points)
(define-constant bronze-tier u100)
(define-constant silver-tier u500)
(define-constant gold-tier u1000)
(define-constant platinum-tier u5000)

;; Data Variables
(define-data-var total-contributions uint u0)
(define-data-var total-contributors uint u0)
(define-data-var total-parks uint u0)
(define-data-var total-disbursed uint u0)

;; Data Maps

;; Park information storage
(define-map parks
  { park-id: uint }
  {
    name: (string-ascii 100),
    location: (string-ascii 200),
    funding-goal: uint,
    total-raised: uint,
    active: bool,
    created-at: uint,
    creator: principal
  }
)

;; Contributor statistics
(define-map contributors
  { contributor: principal }
  {
    total-contributed: uint,
    reputation-points: uint,
    parks-supported: uint,
    first-contribution: uint,
    last-contribution: uint
  }
)

;; Park-specific contributions
(define-map park-contributions
  { park-id: uint, contributor: principal }
  {
    amount-contributed: uint,
    contribution-count: uint,
    last-contribution: uint
  }
)

;; Disbursement records
(define-map disbursements
  { disbursement-id: uint }
  {
    park-id: uint,
    recipient: principal,
    amount: uint,
    purpose: (string-ascii 200),
    timestamp: uint,
    disbursed-by: principal
  }
)

;; Perk claims tracking
(define-map perk-claims
  { contributor: principal, perk-id: uint }
  {
    claimed-at: uint,
    tier: (string-ascii 20)
  }
)

;; Disbursement counter
(define-data-var disbursement-counter uint u0)

;; Private Functions

;; Calculate reputation points from contribution amount
(define-private (calculate-reputation-points (amount uint))
  (/ amount reputation-multiplier)
)

;; Determine contributor tier based on reputation points
(define-private (get-contributor-tier (reputation uint))
  (if (>= reputation platinum-tier)
    "platinum"
    (if (>= reputation gold-tier)
      "gold"
      (if (>= reputation silver-tier)
        "silver"
        (if (>= reputation bronze-tier)
          "bronze"
          "none"
        )
      )
    )
  )
)

;; Update contributor statistics
(define-private (update-contributor-stats (contributor principal) (amount uint))
  (let
    (
      (current-stats (default-to
        {
          total-contributed: u0,
          reputation-points: u0,
          parks-supported: u0,
          first-contribution: stacks-block-height,
          last-contribution: stacks-block-height
        }
        (map-get? contributors { contributor: contributor })
      ))
      (new-reputation (+ (get reputation-points current-stats) (calculate-reputation-points amount)))
    )
    (map-set contributors
      { contributor: contributor }
      {
        total-contributed: (+ (get total-contributed current-stats) amount),
        reputation-points: new-reputation,
        parks-supported: (get parks-supported current-stats),
        first-contribution: (get first-contribution current-stats),
        last-contribution: stacks-block-height
      }
    )
    true
  )
)

;; Update park contribution records
(define-private (update-park-contribution (park-id uint) (contributor principal) (amount uint))
  (let
    (
      (current-contribution (default-to
        {
          amount-contributed: u0,
          contribution-count: u0,
          last-contribution: stacks-block-height
        }
        (map-get? park-contributions { park-id: park-id, contributor: contributor })
      ))
    )
    (map-set park-contributions
      { park-id: park-id, contributor: contributor }
      {
        amount-contributed: (+ (get amount-contributed current-contribution) amount),
        contribution-count: (+ (get contribution-count current-contribution) u1),
        last-contribution: stacks-block-height
      }
    )
    true
  )
)

;; Public Functions

;; Register a new park
(define-public (register-park (name (string-ascii 100)) (location (string-ascii 200)) (funding-goal uint))
  (let
    (
      (new-park-id (+ (var-get total-parks) u1))
    )
    (asserts! (> funding-goal u0) err-invalid-amount)
    (asserts! (is-none (map-get? parks { park-id: new-park-id })) err-already-exists)
    
    (map-set parks
      { park-id: new-park-id }
      {
        name: name,
        location: location,
        funding-goal: funding-goal,
        total-raised: u0,
        active: true,
        created-at: stacks-block-height,
        creator: tx-sender
      }
    )
    
    (var-set total-parks new-park-id)
    (ok new-park-id)
  )
)

;; Make a contribution to a specific park
(define-public (contribute-to-park (park-id uint) (amount uint))
  (let
    (
      (park-info (unwrap! (map-get? parks { park-id: park-id }) err-not-found))
      (contributor-exists (is-some (map-get? contributors { contributor: tx-sender })))
    )
    (asserts! (get active park-info) err-invalid-park)
    (asserts! (>= amount minimum-contribution) err-below-minimum)
    (asserts! (< (get total-raised park-info) (get funding-goal park-info)) err-goal-reached)
    
    ;; Transfer STX to contract
    (try! (stx-transfer? amount tx-sender (as-contract tx-sender)))
    
    ;; Update park totals
    (map-set parks
      { park-id: park-id }
      (merge park-info { total-raised: (+ (get total-raised park-info) amount) })
    )
    
    ;; Update contributor stats
    (update-contributor-stats tx-sender amount)
    
    ;; Update park-specific contribution
    (update-park-contribution park-id tx-sender amount)
    
    ;; Update global stats
    (var-set total-contributions (+ (var-get total-contributions) amount))
    
    ;; Increment contributor count if new contributor
    (if (not contributor-exists)
      (var-set total-contributors (+ (var-get total-contributors) u1))
      true
    )
    
    (ok true)
  )
)

;; Disburse funds for maintenance work
(define-public (disburse-funds (park-id uint) (recipient principal) (amount uint) (purpose (string-ascii 200)))
  (let
    (
      (park-info (unwrap! (map-get? parks { park-id: park-id }) err-not-found))
      (contract-balance (stx-get-balance (as-contract tx-sender)))
      (new-disbursement-id (+ (var-get disbursement-counter) u1))
    )
    (asserts! (is-eq tx-sender contract-owner) err-owner-only)
    (asserts! (> amount u0) err-invalid-amount)
    (asserts! (<= amount contract-balance) err-insufficient-funds)
    
    ;; Transfer funds to recipient
    (try! (as-contract (stx-transfer? amount tx-sender recipient)))
    
    ;; Record disbursement
    (map-set disbursements
      { disbursement-id: new-disbursement-id }
      {
        park-id: park-id,
        recipient: recipient,
        amount: amount,
        purpose: purpose,
        timestamp: stacks-block-height,
        disbursed-by: tx-sender
      }
    )
    
    ;; Update counters
    (var-set disbursement-counter new-disbursement-id)
    (var-set total-disbursed (+ (var-get total-disbursed) amount))
    
    (ok new-disbursement-id)
  )
)

;; Update park funding goal
(define-public (update-park-goal (park-id uint) (new-goal uint))
  (let
    (
      (park-info (unwrap! (map-get? parks { park-id: park-id }) err-not-found))
    )
    (asserts! (is-eq tx-sender contract-owner) err-owner-only)
    (asserts! (> new-goal u0) err-invalid-amount)
    
    (map-set parks
      { park-id: park-id }
      (merge park-info { funding-goal: new-goal })
    )
    
    (ok true)
  )
)

;; Toggle park active status
(define-public (toggle-park-status (park-id uint))
  (let
    (
      (park-info (unwrap! (map-get? parks { park-id: park-id }) err-not-found))
    )
    (asserts! (is-eq tx-sender contract-owner) err-owner-only)
    
    (map-set parks
      { park-id: park-id }
      (merge park-info { active: (not (get active park-info)) })
    )
    
    (ok true)
  )
)

;; Claim a community perk
(define-public (claim-perk (perk-id uint))
  (let
    (
      (contributor-stats (unwrap! (map-get? contributors { contributor: tx-sender }) err-not-found))
      (reputation (get reputation-points contributor-stats))
      (tier (get-contributor-tier reputation))
    )
    (asserts! (not (is-eq tier "none")) err-unauthorized)
    (asserts! (is-none (map-get? perk-claims { contributor: tx-sender, perk-id: perk-id })) err-already-exists)
    
    (map-set perk-claims
      { contributor: tx-sender, perk-id: perk-id }
      {
        claimed-at: stacks-block-height,
        tier: tier
      }
    )
    
    (ok tier)
  )
)

;; Emergency withdrawal (owner only)
(define-public (emergency-withdrawal (amount uint) (recipient principal))
  (begin
    (asserts! (is-eq tx-sender contract-owner) err-owner-only)
    (asserts! (> amount u0) err-invalid-amount)
    (asserts! (<= amount (stx-get-balance (as-contract tx-sender))) err-insufficient-funds)
    
    (try! (as-contract (stx-transfer? amount tx-sender recipient)))
    (ok true)
  )
)

;; Read-only Functions

;; Get park information
(define-read-only (get-park-info (park-id uint))
  (map-get? parks { park-id: park-id })
)

;; Get contributor statistics
(define-read-only (get-contributor-stats (contributor principal))
  (map-get? contributors { contributor: contributor })
)

;; Get park-specific contribution
(define-read-only (get-park-contribution (park-id uint) (contributor principal))
  (map-get? park-contributions { park-id: park-id, contributor: contributor })
)

;; Get disbursement record
(define-read-only (get-disbursement (disbursement-id uint))
  (map-get? disbursements { disbursement-id: disbursement-id })
)

;; Check perk eligibility
(define-read-only (check-perk-eligibility (contributor principal))
  (let
    (
      (stats (map-get? contributors { contributor: contributor }))
    )
    (match stats
      contributor-data
        (let
          (
            (reputation (get reputation-points contributor-data))
          )
          (ok {
            tier: (get-contributor-tier reputation),
            reputation: reputation,
            total-contributed: (get total-contributed contributor-data)
          })
        )
      (ok { tier: "none", reputation: u0, total-contributed: u0 })
    )
  )
)

;; Get contract statistics
(define-read-only (get-contract-stats)
  (ok {
    total-contributions: (var-get total-contributions),
    total-contributors: (var-get total-contributors),
    total-parks: (var-get total-parks),
    total-disbursed: (var-get total-disbursed),
    contract-balance: (stx-get-balance (as-contract tx-sender))
  })
)

;; Get park funding progress
(define-read-only (get-park-progress (park-id uint))
  (let
    (
      (park-info (map-get? parks { park-id: park-id }))
    )
    (match park-info
      park-data
        (let
          (
            (raised (get total-raised park-data))
            (goal (get funding-goal park-data))
            (progress (/ (* raised u100) goal))
          )
          (ok {
            raised: raised,
            goal: goal,
            progress-percentage: progress,
            remaining: (- goal raised)
          })
        )
      err-not-found
    )
  )
)

;; Check if perk has been claimed
(define-read-only (has-claimed-perk (contributor principal) (perk-id uint))
  (is-some (map-get? perk-claims { contributor: contributor, perk-id: perk-id }))
)

;; Get total parks count
(define-read-only (get-total-parks)
  (ok (var-get total-parks))
)

;; Get contract owner
(define-read-only (get-contract-owner)
  (ok contract-owner)
)

;; title: park-maintenance-fund
;; version:
;; summary:
;; description:

;; traits
;;

;; token definitions
;;

;; constants
;;

;; data vars
;;

;; data maps
;;

;; public functions
;;

;; read only functions
;;

;; private functions
;;

