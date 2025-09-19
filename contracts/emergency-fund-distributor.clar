;; Emergency Fund Distributor Contract
;; Rapid emergency fund distribution to affected policyholders

;; Constants
(define-constant CONTRACT-OWNER tx-sender)
(define-constant ERR-UNAUTHORIZED (err u401))
(define-constant ERR-INSUFFICIENT-FUNDS (err u402))
(define-constant ERR-POLICY-NOT-FOUND (err u403))
(define-constant ERR-POLICY-EXPIRED (err u404))
(define-constant ERR-INVALID-AMOUNT (err u405))
(define-constant ERR-ALREADY-CLAIMED (err u406))
(define-constant ERR-CLAIM-NOT-FOUND (err u407))
(define-constant ERR-INVALID-PARAMETERS (err u408))
(define-constant ERR-POLICY-EXISTS (err u409))

;; Policy status constants
(define-constant STATUS-ACTIVE u1)
(define-constant STATUS-EXPIRED u2)
(define-constant STATUS-CLAIMED u3)
(define-constant STATUS-SUSPENDED u4)

;; Data Variables
(define-data-var contract-admin principal CONTRACT-OWNER)
(define-data-var total-fund-balance uint u0)
(define-data-var total-policies uint u0)
(define-data-var total-claims-processed uint u0)
(define-data-var total-payouts-distributed uint u0)
(define-data-var minimum-fund-balance uint u1000000) ;; Minimum balance to maintain
(define-data-var policy-duration uint u52560) ;; Default 1 year in blocks

;; Data Maps

;; Insurance policies
(define-map insurance-policies
  { policy-holder: principal, zone-id: uint }
  {
    coverage-amount: uint,
    premium-paid: uint,
    policy-start: uint,
    policy-expiry: uint,
    status: uint,
    claims-count: uint,
    total-claims-amount: uint,
    last-claim-block: uint
  }
)

;; Claims tracking
(define-map claims
  { claim-id: uint }
  {
    policy-holder: principal,
    zone-id: uint,
    earthquake-id: (string-ascii 64),
    claim-amount: uint,
    claim-timestamp: uint,
    processed: bool,
    approved: bool,
    payout-amount: uint,
    processed-at: uint
  }
)

;; Emergency fund contributions
(define-map fund-contributions
  { contributor: principal }
  {
    total-contributed: uint,
    last-contribution: uint,
    contribution-count: uint
  }
)

;; Policyholder balances for premium payments
(define-map policyholder-balances
  { holder: principal }
  { balance: uint }
)

;; Emergency payout tracking
(define-map emergency-payouts
  { earthquake-id: (string-ascii 64), zone-id: uint }
  {
    total-affected-policies: uint,
    total-payout-amount: uint,
    processed-claims: uint,
    payout-timestamp: uint,
    average-payout: uint
  }
)

;; Auto-increment for claim IDs
(define-data-var next-claim-id uint u1)

;; Public Functions

;; Purchase insurance policy
(define-public (purchase-policy
    (zone-id uint)
    (coverage-amount uint)
    (premium-amount uint)
  )
  (let (
    (existing-policy (map-get? insurance-policies { policy-holder: tx-sender, zone-id: zone-id }))
    (policy-end (+ stacks-block-height (var-get policy-duration)))
  )
    ;; Check if policy already exists and is active
    (asserts! (or (is-none existing-policy)
                  (is-eq (get status (unwrap-panic existing-policy)) STATUS-EXPIRED))
              ERR-POLICY-EXISTS)
    
    ;; Validate parameters
    (asserts! (> coverage-amount u0) ERR-INVALID-AMOUNT)
    (asserts! (> premium-amount u0) ERR-INVALID-AMOUNT)
    
    ;; Transfer premium to contract
    (try! (stx-transfer? premium-amount tx-sender (as-contract tx-sender)))
    
    ;; Create or update policy
    (map-set insurance-policies
      { policy-holder: tx-sender, zone-id: zone-id }
      {
        coverage-amount: coverage-amount,
        premium-paid: premium-amount,
        policy-start: stacks-block-height,
        policy-expiry: policy-end,
        status: STATUS-ACTIVE,
        claims-count: u0,
        total-claims-amount: u0,
        last-claim-block: u0
      }
    )
    
    ;; Update fund balance
    (var-set total-fund-balance (+ (var-get total-fund-balance) premium-amount))
    
    ;; Increment total policies if new policy
    (if (is-none existing-policy)
      (var-set total-policies (+ (var-get total-policies) u1))
      true
    )
    
    (ok true)
  )
)

;; Process automatic claim for earthquake
(define-public (process-claim
    (policy-holder principal)
    (zone-id uint)
    (earthquake-id (string-ascii 64))
    (calculated-payout uint)
  )
  (let (
    (policy (unwrap! (map-get? insurance-policies { policy-holder: policy-holder, zone-id: zone-id })
                     ERR-POLICY-NOT-FOUND))
    (claim-id (var-get next-claim-id))
  )
    ;; Validate policy is active and not expired
    (asserts! (is-eq (get status policy) STATUS-ACTIVE) ERR-POLICY-EXPIRED)
    (asserts! (> (get policy-expiry policy) stacks-block-height) ERR-POLICY-EXPIRED)
    
    ;; Validate payout amount
    (asserts! (> calculated-payout u0) ERR-INVALID-AMOUNT)
    (asserts! (<= calculated-payout (get coverage-amount policy)) ERR-INVALID-AMOUNT)
    
    ;; Check sufficient fund balance
    (asserts! (>= (var-get total-fund-balance) calculated-payout) ERR-INSUFFICIENT-FUNDS)
    
    ;; Create claim record
    (map-set claims
      { claim-id: claim-id }
      {
        policy-holder: policy-holder,
        zone-id: zone-id,
        earthquake-id: earthquake-id,
        claim-amount: calculated-payout,
        claim-timestamp: stacks-block-height,
        processed: true,
        approved: true,
        payout-amount: calculated-payout,
        processed-at: stacks-block-height
      }
    )
    
    ;; Update policy with claim information
    (map-set insurance-policies
      { policy-holder: policy-holder, zone-id: zone-id }
      (merge policy {
        claims-count: (+ (get claims-count policy) u1),
        total-claims-amount: (+ (get total-claims-amount policy) calculated-payout),
        last-claim-block: stacks-block-height
      })
    )
    
    ;; Increment claim ID for next claim
    (var-set next-claim-id (+ claim-id u1))
    
    ;; Update totals
    (var-set total-claims-processed (+ (var-get total-claims-processed) u1))
    (var-set total-payouts-distributed (+ (var-get total-payouts-distributed) calculated-payout))
    
    (ok claim-id)
  )
)

;; Distribute emergency funds to affected areas
(define-public (distribute-funds
    (policy-holder principal)
    (claim-id uint)
  )
  (let (
    (claim (unwrap! (map-get? claims { claim-id: claim-id }) ERR-CLAIM-NOT-FOUND))
    (payout-amount (get payout-amount claim))
  )
    ;; Validate claim belongs to the policy holder
    (asserts! (is-eq (get policy-holder claim) policy-holder) ERR-UNAUTHORIZED)
    
    ;; Validate claim is approved and processed
    (asserts! (and (get processed claim) (get approved claim)) ERR-CLAIM-NOT-FOUND)
    
    ;; Check sufficient contract balance
    (asserts! (>= (stx-get-balance (as-contract tx-sender)) payout-amount) ERR-INSUFFICIENT-FUNDS)
    
    ;; Transfer payout to policy holder
    (try! (as-contract (stx-transfer? payout-amount tx-sender policy-holder)))
    
    ;; Update fund balance
    (var-set total-fund-balance (- (var-get total-fund-balance) payout-amount))
    
    (ok true)
  )
)

;; Contribute to emergency fund
(define-public (contribute-to-fund (amount uint))
  (let (
    (existing-contribution (default-to 
      { total-contributed: u0, last-contribution: u0, contribution-count: u0 }
      (map-get? fund-contributions { contributor: tx-sender })
    ))
  )
    ;; Validate contribution amount
    (asserts! (> amount u0) ERR-INVALID-AMOUNT)
    
    ;; Transfer contribution to contract
    (try! (stx-transfer? amount tx-sender (as-contract tx-sender)))
    
    ;; Update contribution record
    (map-set fund-contributions
      { contributor: tx-sender }
      {
        total-contributed: (+ (get total-contributed existing-contribution) amount),
        last-contribution: amount,
        contribution-count: (+ (get contribution-count existing-contribution) u1)
      }
    )
    
    ;; Update total fund balance
    (var-set total-fund-balance (+ (var-get total-fund-balance) amount))
    
    (ok true)
  )
)

;; Update policy status
(define-public (update-policy-status
    (policy-holder principal)
    (zone-id uint)
    (new-status uint)
  )
  (let (
    (policy (unwrap! (map-get? insurance-policies { policy-holder: policy-holder, zone-id: zone-id })
                     ERR-POLICY-NOT-FOUND))
  )
    ;; Only admin can update policy status
    (asserts! (is-eq tx-sender (var-get contract-admin)) ERR-UNAUTHORIZED)
    
    ;; Validate status
    (asserts! (and (>= new-status STATUS-ACTIVE) (<= new-status STATUS-SUSPENDED)) ERR-INVALID-PARAMETERS)
    
    ;; Update policy status
    (map-set insurance-policies
      { policy-holder: policy-holder, zone-id: zone-id }
      (merge policy { status: new-status })
    )
    
    (ok true)
  )
)

;; Update minimum fund balance requirement
(define-public (update-minimum-fund-balance (new-minimum uint))
  (begin
    ;; Only admin can update minimum balance
    (asserts! (is-eq tx-sender (var-get contract-admin)) ERR-UNAUTHORIZED)
    
    ;; Validate minimum amount
    (asserts! (> new-minimum u0) ERR-INVALID-AMOUNT)
    
    ;; Update minimum fund balance
    (var-set minimum-fund-balance new-minimum)
    
    (ok true)
  )
)

;; Batch process multiple claims for an earthquake event
(define-public (batch-process-earthquake-claims
    (earthquake-id (string-ascii 64))
    (zone-id uint)
    (affected-policies (list 50 { holder: principal, payout: uint }))
  )
  (let (
    (total-payout (fold + (map get-payout affected-policies) u0))
    (policy-count (len affected-policies))
  )
    ;; Only admin can batch process claims
    (asserts! (is-eq tx-sender (var-get contract-admin)) ERR-UNAUTHORIZED)
    
    ;; Check sufficient funds for batch payout
    (asserts! (>= (var-get total-fund-balance) total-payout) ERR-INSUFFICIENT-FUNDS)
    
    ;; Process each claim in the batch
    (try! (fold process-single-claim affected-policies (ok true)))
    
    ;; Record emergency payout statistics
    (map-set emergency-payouts
      { earthquake-id: earthquake-id, zone-id: zone-id }
      {
        total-affected-policies: policy-count,
        total-payout-amount: total-payout,
        processed-claims: policy-count,
        payout-timestamp: stacks-block-height,
        average-payout: (if (> policy-count u0) (/ total-payout policy-count) u0)
      }
    )
    
    (ok { processed: policy-count, total-amount: total-payout })
  )
)

;; Read-only Functions

;; Get policy information
(define-read-only (get-policy (policy-holder principal) (zone-id uint))
  (map-get? insurance-policies { policy-holder: policy-holder, zone-id: zone-id })
)

;; Get claim information
(define-read-only (get-claim (claim-id uint))
  (map-get? claims { claim-id: claim-id })
)

;; Get fund contribution information
(define-read-only (get-contribution (contributor principal))
  (map-get? fund-contributions { contributor: contributor })
)

;; Get emergency payout statistics
(define-read-only (get-emergency-payout-stats (earthquake-id (string-ascii 64)) (zone-id uint))
  (map-get? emergency-payouts { earthquake-id: earthquake-id, zone-id: zone-id })
)

;; Get total fund balance
(define-read-only (get-total-fund-balance)
  (var-get total-fund-balance)
)

;; Get contract balance (actual STX balance)
(define-read-only (get-contract-balance)
  (stx-get-balance (as-contract tx-sender))
)

;; Get total policies count
(define-read-only (get-total-policies)
  (var-get total-policies)
)

;; Get total claims processed
(define-read-only (get-total-claims-processed)
  (var-get total-claims-processed)
)

;; Get total payouts distributed
(define-read-only (get-total-payouts-distributed)
  (var-get total-payouts-distributed)
)

;; Get minimum fund balance requirement
(define-read-only (get-minimum-fund-balance)
  (var-get minimum-fund-balance)
)

;; Get next claim ID
(define-read-only (get-next-claim-id)
  (var-get next-claim-id)
)

;; Check if policy is active and valid
(define-read-only (is-policy-active (policy-holder principal) (zone-id uint))
  (match (map-get? insurance-policies { policy-holder: policy-holder, zone-id: zone-id })
    policy
    (and 
      (is-eq (get status policy) STATUS-ACTIVE)
      (> (get policy-expiry policy) stacks-block-height)
    )
    false
  )
)

;; Calculate available coverage for a policy
(define-read-only (get-available-coverage (policy-holder principal) (zone-id uint))
  (match (map-get? insurance-policies { policy-holder: policy-holder, zone-id: zone-id })
    policy
    (if (and 
          (is-eq (get status policy) STATUS-ACTIVE)
          (> (get policy-expiry policy) stacks-block-height))
      (ok (- (get coverage-amount policy) (get total-claims-amount policy)))
      (err ERR-POLICY-EXPIRED)
    )
    (err ERR-POLICY-NOT-FOUND)
  )
)

;; Get contract admin
(define-read-only (get-contract-admin)
  (var-get contract-admin)
)

;; Check if fund balance meets minimum requirement
(define-read-only (meets-minimum-fund-requirement)
  (>= (var-get total-fund-balance) (var-get minimum-fund-balance))
)

;; Private Functions

;; Helper function for batch processing
(define-private (process-single-claim (policy-item { holder: principal, payout: uint }) (result (response bool uint)))
  (match result
    success 
    (let (
      (claim-id (var-get next-claim-id))
    )
      ;; Create claim record for this policy
      (map-set claims
        { claim-id: claim-id }
        {
          policy-holder: (get holder policy-item),
          zone-id: u0, ;; Will be set by caller context
          earthquake-id: "batch-processed",
          claim-amount: (get payout policy-item),
          claim-timestamp: stacks-block-height,
          processed: true,
          approved: true,
          payout-amount: (get payout policy-item),
          processed-at: stacks-block-height
        }
      )
      
      ;; Increment claim ID
      (var-set next-claim-id (+ claim-id u1))
      
      ;; Update totals
      (var-set total-claims-processed (+ (var-get total-claims-processed) u1))
      (var-set total-payouts-distributed (+ (var-get total-payouts-distributed) (get payout policy-item)))
      
      (ok true)
    )
    error (err error)
  )
)

;; Helper function to get payout from policy item
(define-private (get-payout (policy-item { holder: principal, payout: uint }))
  (get payout policy-item)
)

;; title: emergency-fund-distributor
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

