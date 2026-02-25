;; ===== CONSTANTS =====

(define-constant CONTRACT-OWNER        tx-sender)
(define-constant ERR-NOT-AUTHORIZED    (err u100))
(define-constant ERR-INVALID-INPUT     (err u101))
(define-constant ERR-TOKEN-NOT-FOUND   (err u102))
(define-constant ERR-TOKEN-EXISTS      (err u103))
(define-constant ERR-INSUFFICIENT-BAL  (err u104))
(define-constant ERR-SELF-APPROVAL     (err u105))
(define-constant ERR-NOT-APPROVED      (err u106))
(define-constant ERR-FROZEN            (err u108))

;; ===== DATA MAPS =====

;; Token type definitions (analogous to ERC1155 token types)
(define-map token-types
  { token-id: uint }
  {
    creator:      principal,
    uri:          (string-ascii 256),
    max-supply:   (optional uint),
    total-minted: uint,
    total-burned: uint,
    fungible:     bool,
    frozen:       bool,
    created-at:   uint
  }
)

;; Per-account balance for each token type
(define-map balances
  { account: principal, token-id: uint }
  { amount: uint }
)

;; Operator approvals - ERC1155-style: approve ALL tokens for an operator
(define-map operator-approvals
  { owner: principal, operator: principal }
  { approved: bool }
)

;; Per-token-type approval for single transfers (granular control)
(define-map token-approvals
  { owner: principal, operator: principal, token-id: uint }
  { allowance: uint }
)

;; ===== DATA VARIABLES =====

(define-data-var token-type-count uint u0)
(define-data-var total-transfers   uint u0)

;; ===== PRIVATE HELPERS =====

(define-private (is-owner)
  (is-eq tx-sender CONTRACT-OWNER)
)

(define-private (get-balance-of (account principal) (token-id uint))
  (default-to u0 (get amount (map-get? balances { account: account, token-id: token-id })))
)

(define-private (is-approved-for-all (owner principal) (operator principal))
  (default-to false
    (get approved (map-get? operator-approvals { owner: owner, operator: operator })))
)

(define-private (credit (account principal) (token-id uint) (amount uint))
  (let ((cur (get-balance-of account token-id)))
    (map-set balances { account: account, token-id: token-id }
      { amount: (+ cur amount) })
    true)
)

(define-private (debit (account principal) (token-id uint) (amount uint))
  (let ((cur (get-balance-of account token-id)))
    (asserts! (>= cur amount) ERR-INSUFFICIENT-BAL)
    (map-set balances { account: account, token-id: token-id }
      { amount: (- cur amount) })
    (ok true))
)

;; ===== PUBLIC FUNCTIONS =====

;; Create a new token type - returns its token-id
(define-public (create-token-type
    (uri        (string-ascii 256))
    (max-supply (optional uint))
    (fungible   bool))
  (begin
    (asserts! (> (len uri) u0) ERR-INVALID-INPUT)
    (let ((new-id (+ (var-get token-type-count) u1)))
      (map-set token-types { token-id: new-id }
        { creator: tx-sender, uri: uri, max-supply: max-supply,
          total-minted: u0, total-burned: u0, fungible: fungible,
          frozen: false, created-at: stacks-block-height })
      (var-set token-type-count new-id)
      (ok new-id)
    )
  )
)

;; Mint tokens of a given type (creator only)
(define-public (mint (token-id uint) (to principal) (amount uint))
  (begin
    (asserts! (> amount u0) ERR-INVALID-INPUT)
    (match (map-get? token-types { token-id: token-id })
      tt (begin
           (asserts! (is-eq tx-sender (get creator tt)) ERR-NOT-AUTHORIZED)
           (asserts! (not (get frozen tt)) ERR-FROZEN)
           (match (get max-supply tt)
             cap (asserts! (<= (+ (get total-minted tt) amount) cap) ERR-INVALID-INPUT)
             true)
           (map-set token-types { token-id: token-id }
             (merge tt { total-minted: (+ (get total-minted tt) amount) }))
           (credit to token-id amount)
           (ok true))
      ERR-TOKEN-NOT-FOUND)
  )
)

;; Burn tokens (holder only)
(define-public (burn (token-id uint) (amount uint))
  (begin
    (asserts! (> amount u0) ERR-INVALID-INPUT)
    (match (map-get? token-types { token-id: token-id })
      tt (begin
           (asserts! (not (get frozen tt)) ERR-FROZEN)
           (try! (debit tx-sender token-id amount))
           (map-set token-types { token-id: token-id }
             (merge tt { total-burned: (+ (get total-burned tt) amount) }))
           (ok true))
      ERR-TOKEN-NOT-FOUND)
  )
)

;; Transfer a single token type
(define-public (transfer (token-id uint) (from principal) (to principal) (amount uint))
  (begin
    (asserts! (> amount u0) ERR-INVALID-INPUT)
    (asserts! (not (is-eq from to)) ERR-INVALID-INPUT)
    (asserts!
      (or (is-eq tx-sender from)
          (is-approved-for-all from tx-sender)
          (>= (default-to u0
                (get allowance (map-get? token-approvals
                  { owner: from, operator: tx-sender, token-id: token-id })))
              amount))
      ERR-NOT-APPROVED)
    (match (map-get? token-types { token-id: token-id })
      tt (begin
           (asserts! (not (get frozen tt)) ERR-FROZEN)
           (try! (debit from token-id amount))
           (credit to token-id amount)
           (var-set total-transfers (+ (var-get total-transfers) u1))
           (ok true))
      ERR-TOKEN-NOT-FOUND)
  )
)

;; Batch transfer - mirrors ERC1155 safeBatchTransferFrom
;; Accepts a list of {token-id, amount} tuples for atomic multi-token transfers
(define-public (batch-transfer
    (from    principal)
    (to      principal)
    (entries (list 10 { token-id: uint, amount: uint })))
  (begin
    (asserts! (not (is-eq from to)) ERR-INVALID-INPUT)
    (asserts! (> (len entries) u0) ERR-INVALID-INPUT)
    (asserts!
      (or (is-eq tx-sender from)
          (is-approved-for-all from tx-sender))
      ERR-NOT-APPROVED)
    (try! (fold batch-transfer-iter entries (ok { from: from, to: to })))
    (ok true)
  )
)

;; Internal fold helper for batch-transfer
(define-private (batch-transfer-iter
    (entry { token-id: uint, amount: uint })
    (acc   (response { from: principal, to: principal } uint)))
  (match acc
    state (begin
            (try! (debit (get from state) (get token-id entry) (get amount entry)))
            (credit (get to state) (get token-id entry) (get amount entry))
            (var-set total-transfers (+ (var-get total-transfers) u1))
            (ok state))
    err-code (err err-code))
)

;; Approve an operator for ALL token types owned by caller
(define-public (set-approval-for-all (operator principal) (approved bool))
  (begin
    (asserts! (not (is-eq tx-sender operator)) ERR-SELF-APPROVAL)
    (map-set operator-approvals { owner: tx-sender, operator: operator }
      { approved: approved })
    (ok true)
  )
)

;; Approve operator for a specific token-id up to an allowance amount
(define-public (approve-token (operator principal) (token-id uint) (allowance uint))
  (begin
    (asserts! (not (is-eq tx-sender operator)) ERR-SELF-APPROVAL)
    (map-set token-approvals { owner: tx-sender, operator: operator, token-id: token-id }
      { allowance: allowance })
    (ok true)
  )
)

;; Freeze a token type - no further minting, burning, or transfers (creator only)
(define-public (freeze-token (token-id uint))
  (match (map-get? token-types { token-id: token-id })
    tt (begin
         (asserts! (is-eq tx-sender (get creator tt)) ERR-NOT-AUTHORIZED)
         (map-set token-types { token-id: token-id }
           (merge tt { frozen: true }))
         (ok true))
    ERR-TOKEN-NOT-FOUND)
)

;; ===== READ-ONLY FUNCTIONS =====

(define-read-only (get-token-type (token-id uint))
  (map-get? token-types { token-id: token-id })
)

(define-read-only (balance-of (account principal) (token-id uint))
  (ok (get-balance-of account token-id))
)

(define-read-only (is-approved-operator (owner principal) (operator principal))
  (ok (is-approved-for-all owner operator))
)

(define-read-only (get-token-allowance (owner principal) (operator principal) (token-id uint))
  (ok (default-to u0
    (get allowance (map-get? token-approvals { owner: owner, operator: operator, token-id: token-id }))))
)

(define-read-only (get-circulating-supply (token-id uint))
  (match (map-get? token-types { token-id: token-id })
    tt (ok (- (get total-minted tt) (get total-burned tt)))
    ERR-TOKEN-NOT-FOUND)
)

(define-read-only (get-stats)
  (ok {
    total-token-types: (var-get token-type-count),
    total-transfers:   (var-get total-transfers)
  })
)
