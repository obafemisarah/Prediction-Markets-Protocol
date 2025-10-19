;; Prediction Markets Protocol
;; A decentralized prediction market where users can create markets, place bets, and resolve outcomes

;; Constants
(define-constant contract-owner tx-sender)
(define-constant err-owner-only (err u100))
(define-constant err-not-found (err u101))
(define-constant err-already-exists (err u102))
(define-constant err-market-closed (err u103))
(define-constant err-market-resolved (err u104))
(define-constant err-invalid-outcome (err u105))
(define-constant err-insufficient-balance (err u106))
(define-constant err-already-claimed (err u107))
(define-constant err-not-resolved (err u108))
(define-constant err-unauthorized (err u109))
(define-constant err-invalid-amount (err u110))

;; Data Variables
(define-data-var market-nonce uint u0)
(define-data-var platform-fee-percent uint u2) ;; 2% platform fee

;; Market Status
(define-constant status-open u1)
(define-constant status-closed u2)
(define-constant status-resolved u3)

;; Data Maps
(define-map markets
  uint
  {
    creator: principal,
    question: (string-ascii 256),
    end-time: uint,
    resolution-time: uint,
    total-yes: uint,
    total-no: uint,
    status: uint,
    winning-outcome: (optional bool),
    resolver: principal
  }
)

(define-map user-positions
  {market-id: uint, user: principal}
  {
    yes-amount: uint,
    no-amount: uint,
    claimed: bool
  }
)

(define-map market-creators
  principal
  (list 100 uint)
)

;; Read-only functions
(define-read-only (get-market (market-id uint))
  (map-get? markets market-id)
)

(define-read-only (get-user-position (market-id uint) (user principal))
  (map-get? user-positions {market-id: market-id, user: user})
)

(define-read-only (get-market-nonce)
  (var-get market-nonce)
)

(define-read-only (get-platform-fee)
  (var-get platform-fee-percent)
)

(define-read-only (calculate-payout (market-id uint) (user principal))
  (let (
    (market (unwrap! (get-market market-id) err-not-found))
    (position (unwrap! (get-user-position market-id user) err-not-found))
    (winning-outcome (unwrap! (get winning-outcome market) err-not-resolved))
  )
    (if winning-outcome
      (if (> (get yes-amount position) u0)
        (ok (/ (* (get yes-amount position) (+ (get total-yes market) (get total-no market))) (get total-yes market)))
        (ok u0)
      )
      (if (> (get no-amount position) u0)
        (ok (/ (* (get no-amount position) (+ (get total-yes market) (get total-no market))) (get total-no market)))
        (ok u0)
      )
    )
  )
)

(define-read-only (get-odds (market-id uint))
  (let (
    (market (unwrap! (get-market market-id) err-not-found))
    (total-yes (get total-yes market))
    (total-no (get total-no market))
    (total (+ total-yes total-no))
  )
    (if (is-eq total u0)
      (ok {yes-odds: u50, no-odds: u50})
      (ok {
        yes-odds: (/ (* total-yes u100) total),
        no-odds: (/ (* total-no u100) total)
      })
    )
  )
)

;; Public functions
(define-public (create-market (question (string-ascii 256)) (end-time uint) (resolution-time uint))
  (let (
    (market-id (var-get market-nonce))
  )
    (asserts! (> end-time block-height) err-invalid-amount)
    (asserts! (> resolution-time end-time) err-invalid-amount)
    (map-set markets market-id {
      creator: tx-sender,
      question: question,
      end-time: end-time,
      resolution-time: resolution-time,
      total-yes: u0,
      total-no: u0,
      status: status-open,
      winning-outcome: none,
      resolver: tx-sender
    })
    (var-set market-nonce (+ market-id u1))
    (ok market-id)
  )
)

(define-public (place-bet (market-id uint) (outcome bool) (amount uint))
  (let (
    (market (unwrap! (get-market market-id) err-not-found))
    (position (default-to {yes-amount: u0, no-amount: u0, claimed: false}
                (get-user-position market-id tx-sender)))
  )
    (asserts! (> amount u0) err-invalid-amount)
    (asserts! (is-eq (get status market) status-open) err-market-closed)
    (asserts! (<= block-height (get end-time market)) err-market-closed)
    (try! (stx-transfer? amount tx-sender (as-contract tx-sender)))
    (if outcome
      (begin
        (map-set markets market-id (merge market {
          total-yes: (+ (get total-yes market) amount)
        }))
        (map-set user-positions {market-id: market-id, user: tx-sender}
          (merge position {yes-amount: (+ (get yes-amount position) amount)}))
      )
      (begin
        (map-set markets market-id (merge market {
          total-no: (+ (get total-no market) amount)
        }))
        (map-set user-positions {market-id: market-id, user: tx-sender}
          (merge position {no-amount: (+ (get no-amount position) amount)}))
      )
    )
    (ok true)
  )
)

(define-public (close-market (market-id uint))
  (let (
    (market (unwrap! (get-market market-id) err-not-found))
  )
    (asserts! (or (is-eq tx-sender (get creator market)) (is-eq tx-sender contract-owner))
      err-unauthorized)
    (asserts! (is-eq (get status market) status-open) err-market-closed)
    (map-set markets market-id (merge market {status: status-closed}))
    (ok true)
  )
)

(define-public (resolve-market (market-id uint) (outcome bool))
  (let (
    (market (unwrap! (get-market market-id) err-not-found))
  )
    (asserts! (is-eq tx-sender (get resolver market)) err-unauthorized)
    (asserts! (>= block-height (get resolution-time market)) err-market-closed)
    (asserts! (not (is-eq (get status market) status-resolved)) err-market-resolved)
    (map-set markets market-id (merge market {
      status: status-resolved,
      winning-outcome: (some outcome)
    }))
    (ok true)
  )
)

(define-public (claim-winnings (market-id uint))
  (let (
    (market (unwrap! (get-market market-id) err-not-found))
    (position (unwrap! (get-user-position market-id tx-sender) err-not-found))
    (winning-outcome (unwrap! (get winning-outcome market) err-not-resolved))
    (payout (unwrap! (calculate-payout market-id tx-sender) err-not-found))
    (fee (/ (* payout (var-get platform-fee-percent)) u100))
    (net-payout (- payout fee))
  )
    (asserts! (is-eq (get status market) status-resolved) err-not-resolved)
    (asserts! (not (get claimed position)) err-already-claimed)
    (asserts! (> payout u0) err-insufficient-balance)
    (map-set user-positions {market-id: market-id, user: tx-sender}
      (merge position {claimed: true}))
    (try! (as-contract (stx-transfer? net-payout tx-sender tx-sender)))
    (try! (as-contract (stx-transfer? fee tx-sender contract-owner)))
    (ok net-payout)
  )
)

(define-public (set-platform-fee (new-fee uint))
  (begin
    (asserts! (is-eq tx-sender contract-owner) err-owner-only)
    (asserts! (<= new-fee u10) err-invalid-amount)
    (var-set platform-fee-percent new-fee)
    (ok true)
  )
)

(define-public (emergency-withdraw (market-id uint))
  (let (
    (market (unwrap! (get-market market-id) err-not-found))
    (position (unwrap! (get-user-position market-id tx-sender) err-not-found))
    (total-bet (+ (get yes-amount position) (get no-amount position)))
  )
    (asserts! (is-eq tx-sender contract-owner) err-owner-only)
    (asserts! (> total-bet u0) err-insufficient-balance)
    (try! (as-contract (stx-transfer? total-bet tx-sender tx-sender)))
    (ok total-bet)
  )
)