;; FitDAO - Blockchain Fitness Challenge Platform
;; A decentralized fitness challenge platform with on-chain competitions

;; Constants
(define-constant contract-owner tx-sender)
(define-constant err-owner-only (err u100))
(define-constant err-not-found (err u101))
(define-constant err-already-exists (err u102))
(define-constant err-unauthorized (err u103))
(define-constant err-invalid-params (err u104))
(define-constant err-challenge-not-active (err u105))
(define-constant err-challenge-ended (err u106))
(define-constant err-already-joined (err u107))
(define-constant err-insufficient-funds (err u108))
(define-constant err-max-participants-reached (err u109))
(define-constant err-min-participants-not-met (err u110))
(define-constant err-challenge-not-ended (err u111))
(define-constant err-already-claimed (err u112))
(define-constant err-not-participant (err u113))
(define-constant err-invalid-progress (err u114))

;; Platform fee (2% = 200 basis points)
(define-constant platform-fee-bps u200)
(define-constant bps-divisor u10000)

;; Challenge status codes
(define-constant status-pending u0)
(define-constant status-active u1)
(define-constant status-completed u2)
(define-constant status-cancelled u3)

;; Data Variables
(define-data-var challenge-nonce uint u0)
(define-data-var platform-balance uint u0)
(define-data-var admin principal contract-owner)

;; Data Maps

;; Challenge data structure
(define-map challenges
  { challenge-id: uint }
  {
    creator: principal,
    entry-fee: uint,
    min-participants: uint,
    max-participants: uint,
    current-participants: uint,
    start-block: uint,
    end-block: uint,
    duration-blocks: uint,
    target-goal: uint,
    challenge-type: (string-ascii 32),
    prize-pool: uint,
    status: uint,
    winner: (optional principal),
    top-score: uint,
    created-at: uint
  }
)

;; Participant data structure
(define-map participants
  { challenge-id: uint, participant: principal }
  {
    joined-at: uint,
    current-progress: uint,
    last-update: uint,
    verified: bool,
    claimed-reward: bool,
    final-score: uint,
    rank: uint
  }
)

;; Track which challenges a user has joined
(define-map user-challenges
  { user: principal, challenge-id: uint }
  { joined: bool }
)

;; Progress tracking for verification
(define-map progress-logs
  { challenge-id: uint, participant: principal, log-id: uint }
  {
    progress-value: uint,
    timestamp: uint,
    block-height: uint
  }
)

;; Track number of progress logs per participant
(define-map progress-log-count
  { challenge-id: uint, participant: principal }
  { count: uint }
)

;; Leaderboard entries
(define-map leaderboard
  { challenge-id: uint, rank: uint }
  {
    participant: principal,
    score: uint
  }
)

;; Read-only functions

(define-read-only (get-challenge (challenge-id uint))
  (map-get? challenges { challenge-id: challenge-id })
)

(define-read-only (get-participant-data (challenge-id uint) (participant principal))
  (map-get? participants { challenge-id: challenge-id, participant: participant })
)

(define-read-only (get-platform-balance)
  (var-get platform-balance)
)

(define-read-only (get-admin)
  (var-get admin)
)

(define-read-only (get-challenge-nonce)
  (var-get challenge-nonce)
)

(define-read-only (has-joined-challenge (user principal) (challenge-id uint))
  (default-to false (get joined (map-get? user-challenges { user: user, challenge-id: challenge-id })))
)

(define-read-only (get-progress-log (challenge-id uint) (participant principal) (log-id uint))
  (map-get? progress-logs { challenge-id: challenge-id, participant: participant, log-id: log-id })
)

(define-read-only (get-progress-log-count (challenge-id uint) (participant principal))
  (default-to u0 (get count (map-get? progress-log-count { challenge-id: challenge-id, participant: participant })))
)

(define-read-only (get-leaderboard-entry (challenge-id uint) (rank uint))
  (map-get? leaderboard { challenge-id: challenge-id, rank: rank })
)

(define-read-only (is-challenge-active (challenge-id uint))
  (match (get-challenge challenge-id)
    challenge (and 
                (is-eq (get status challenge) status-active)
                (>= stacks-block-height (get start-block challenge))
                (<= stacks-block-height (get end-block challenge))
              )
    false
  )
)

(define-read-only (is-challenge-ended (challenge-id uint))
  (match (get-challenge challenge-id)
    challenge (> stacks-block-height (get end-block challenge))
    false
  )
)

(define-read-only (calculate-platform-fee (amount uint))
  (/ (* amount platform-fee-bps) bps-divisor)
)

(define-read-only (calculate-prize-pool (entry-fee uint) (participant-count uint))
  (let (
    (total-collected (* entry-fee participant-count))
    (fee (calculate-platform-fee total-collected))
  )
    (- total-collected fee)
  )
)

;; Private functions

(define-private (is-admin (user principal))
  (is-eq user (var-get admin))
)

;; Public functions

;; Create a new fitness challenge
(define-public (create-challenge 
    (entry-fee uint)
    (min-participants uint)
    (max-participants uint)
    (duration-blocks uint)
    (target-goal uint)
    (challenge-type (string-ascii 32))
  )
  (let (
    (challenge-id (+ (var-get challenge-nonce) u1))
    (start-block (+ stacks-block-height u1))
    (end-block (+ stacks-block-height duration-blocks))
  )
    ;; Validation
    (asserts! (> entry-fee u0) err-invalid-params)
    (asserts! (> min-participants u0) err-invalid-params)
    (asserts! (<= min-participants max-participants) err-invalid-params)
    (asserts! (> duration-blocks u0) err-invalid-params)
    (asserts! (> target-goal u0) err-invalid-params)
    
    ;; Store challenge data
    (map-set challenges
      { challenge-id: challenge-id }
      {
        creator: tx-sender,
        entry-fee: entry-fee,
        min-participants: min-participants,
        max-participants: max-participants,
        current-participants: u0,
        start-block: start-block,
        end-block: end-block,
        duration-blocks: duration-blocks,
        target-goal: target-goal,
        challenge-type: challenge-type,
        prize-pool: u0,
        status: status-pending,
        winner: none,
        top-score: u0,
        created-at: stacks-block-height
      }
    )
    
    ;; Increment nonce
    (var-set challenge-nonce challenge-id)
    
    (ok challenge-id)
  )
)

;; Join an existing challenge
(define-public (join-challenge (challenge-id uint))
  (let (
    (challenge (unwrap! (get-challenge challenge-id) err-not-found))
    (entry-fee (get entry-fee challenge))
    (current-participants (get current-participants challenge))
  )
    ;; Validations
    (asserts! (is-eq (get status challenge) status-pending) err-challenge-not-active)
    (asserts! (< current-participants (get max-participants challenge)) err-max-participants-reached)
    (asserts! (not (has-joined-challenge tx-sender challenge-id)) err-already-joined)
    
    ;; Transfer entry fee to contract
    (try! (stx-transfer? entry-fee tx-sender (as-contract tx-sender)))
    
    ;; Update challenge data
    (map-set challenges
      { challenge-id: challenge-id }
      (merge challenge {
        current-participants: (+ current-participants u1),
        prize-pool: (+ (get prize-pool challenge) entry-fee),
        status: (if (>= (+ current-participants u1) (get min-participants challenge))
                    status-active
                    status-pending)
      })
    )
    
    ;; Add participant
    (map-set participants
      { challenge-id: challenge-id, participant: tx-sender }
      {
        joined-at: stacks-block-height,
        current-progress: u0,
        last-update: stacks-block-height,
        verified: false,
        claimed-reward: false,
        final-score: u0,
        rank: u0
      }
    )
    
    ;; Track user challenge
    (map-set user-challenges
      { user: tx-sender, challenge-id: challenge-id }
      { joined: true }
    )
    
    (ok true)
  )
)

;; Submit progress update
(define-public (submit-progress (challenge-id uint) (progress-value uint))
  (let (
    (challenge (unwrap! (get-challenge challenge-id) err-not-found))
    (participant-data (unwrap! (get-participant-data challenge-id tx-sender) err-not-participant))
    (log-count (get-progress-log-count challenge-id tx-sender))
  )
    ;; Validations
    (asserts! (is-challenge-active challenge-id) err-challenge-not-active)
    (asserts! (has-joined-challenge tx-sender challenge-id) err-not-participant)
    (asserts! (> progress-value (get current-progress participant-data)) err-invalid-progress)
    
    ;; Update participant progress
    (map-set participants
      { challenge-id: challenge-id, participant: tx-sender }
      (merge participant-data {
        current-progress: progress-value,
        last-update: stacks-block-height,
        final-score: progress-value
      })
    )
    
    ;; Log progress
    (map-set progress-logs
      { challenge-id: challenge-id, participant: tx-sender, log-id: (+ log-count u1) }
      {
        progress-value: progress-value,
        timestamp: stacks-block-height,
        block-height: stacks-block-height
      }
    )
    
    ;; Update log count
    (map-set progress-log-count
      { challenge-id: challenge-id, participant: tx-sender }
      { count: (+ log-count u1) }
    )
    
    ;; Update challenge top score and winner if necessary
    (if (> progress-value (get top-score challenge))
      (map-set challenges
        { challenge-id: challenge-id }
        (merge challenge {
          top-score: progress-value,
          winner: (some tx-sender)
        })
      )
      true
    )
    
    (ok true)
  )
)

;; Verify participant progress (admin only)
(define-public (verify-participant (challenge-id uint) (participant principal))
  (let (
    (participant-data (unwrap! (get-participant-data challenge-id participant) err-not-participant))
  )
    (asserts! (is-admin tx-sender) err-unauthorized)
    
    (map-set participants
      { challenge-id: challenge-id, participant: participant }
      (merge participant-data { verified: true })
    )
    
    (ok true)
  )
)

;; Complete challenge and finalize results
(define-public (complete-challenge (challenge-id uint))
  (let (
    (challenge (unwrap! (get-challenge challenge-id) err-not-found))
  )
    ;; Validations
    (asserts! (is-challenge-ended challenge-id) err-challenge-not-ended)
    (asserts! (is-eq (get status challenge) status-active) err-challenge-not-active)
    (asserts! (>= (get current-participants challenge) (get min-participants challenge)) err-min-participants-not-met)
    
    ;; Update challenge status
    (map-set challenges
      { challenge-id: challenge-id }
      (merge challenge { status: status-completed })
    )
    
    (ok true)
  )
)

;; Claim reward (winner)
(define-public (claim-reward (challenge-id uint))
  (let (
    (challenge (unwrap! (get-challenge challenge-id) err-not-found))
    (participant-data (unwrap! (get-participant-data challenge-id tx-sender) err-not-participant))
    (prize-pool (get prize-pool challenge))
    (platform-fee (calculate-platform-fee (* (get entry-fee challenge) (get current-participants challenge))))
    (winner-prize (- prize-pool platform-fee))
  )
    ;; Validations
    (asserts! (is-eq (get status challenge) status-completed) err-challenge-not-active)
    (asserts! (not (get claimed-reward participant-data)) err-already-claimed)
    (asserts! (is-eq (some tx-sender) (get winner challenge)) err-unauthorized)
    (asserts! (get verified participant-data) err-unauthorized)
    
    ;; Mark as claimed
    (map-set participants
      { challenge-id: challenge-id, participant: tx-sender }
      (merge participant-data { claimed-reward: true })
    )
    
    ;; Transfer prize to winner
    (try! (as-contract (stx-transfer? winner-prize tx-sender tx-sender)))
    
    ;; Add platform fee to platform balance
    (var-set platform-balance (+ (var-get platform-balance) platform-fee))
    
    (ok winner-prize)
  )
)

;; Cancel challenge (creator or admin only, before it becomes active)
(define-public (cancel-challenge (challenge-id uint))
  (let (
    (challenge (unwrap! (get-challenge challenge-id) err-not-found))
  )
    ;; Validations
    (asserts! (or (is-eq tx-sender (get creator challenge)) (is-admin tx-sender)) err-unauthorized)
    (asserts! (is-eq (get status challenge) status-pending) err-challenge-not-active)
    
    ;; Update status
    (map-set challenges
      { challenge-id: challenge-id }
      (merge challenge { status: status-cancelled })
    )
    
    (ok true)
  )
)

;; Refund participant for cancelled challenge
(define-public (refund-cancelled-challenge (challenge-id uint))
  (let (
    (challenge (unwrap! (get-challenge challenge-id) err-not-found))
    (participant-data (unwrap! (get-participant-data challenge-id tx-sender) err-not-participant))
    (entry-fee (get entry-fee challenge))
  )
    ;; Validations
    (asserts! (is-eq (get status challenge) status-cancelled) err-challenge-not-active)
    (asserts! (has-joined-challenge tx-sender challenge-id) err-not-participant)
    (asserts! (not (get claimed-reward participant-data)) err-already-claimed)
    
    ;; Mark as claimed
    (map-set participants
      { challenge-id: challenge-id, participant: tx-sender }
      (merge participant-data { claimed-reward: true })
    )
    
    ;; Refund entry fee
    (try! (as-contract (stx-transfer? entry-fee tx-sender tx-sender)))
    
    (ok entry-fee)
  )
)

;; Update leaderboard entry (admin only)
(define-public (update-leaderboard (challenge-id uint) (rank uint) (participant principal) (score uint))
  (begin
    (asserts! (is-admin tx-sender) err-unauthorized)
    
    (map-set leaderboard
      { challenge-id: challenge-id, rank: rank }
      {
        participant: participant,
        score: score
      }
    )
    
    (ok true)
  )
)

;; Withdraw platform fees (admin only)
(define-public (withdraw-platform-fees (amount uint) (recipient principal))
  (let (
    (current-balance (var-get platform-balance))
  )
    (asserts! (is-admin tx-sender) err-unauthorized)
    (asserts! (<= amount current-balance) err-insufficient-funds)
    
    (var-set platform-balance (- current-balance amount))
    (try! (as-contract (stx-transfer? amount tx-sender recipient)))
    
    (ok amount)
  )
)

;; Update admin (admin only)
(define-public (update-admin (new-admin principal))
  (begin
    (asserts! (is-admin tx-sender) err-unauthorized)
    (var-set admin new-admin)
    (ok true)
  )
)

;; Emergency pause - activate challenge manually (admin only)
(define-public (force-activate-challenge (challenge-id uint))
  (let (
    (challenge (unwrap! (get-challenge challenge-id) err-not-found))
  )
    (asserts! (is-admin tx-sender) err-unauthorized)
    
    (map-set challenges
      { challenge-id: challenge-id }
      (merge challenge { status: status-active })
    )
    
    (ok true)
  )
)

;; title: fitness-challenge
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

