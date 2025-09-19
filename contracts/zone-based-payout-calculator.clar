;; Zone-Based Payout Calculator Contract
;; Geographic zone-based automatic payouts using earthquake intensity measurements

;; Constants
(define-constant CONTRACT-OWNER tx-sender)
(define-constant ERR-UNAUTHORIZED (err u401))
(define-constant ERR-INVALID-ZONE (err u402))
(define-constant ERR-ZONE-EXISTS (err u403))
(define-constant ERR-ZONE-NOT-FOUND (err u404))
(define-constant ERR-INVALID-PARAMETERS (err u405))
(define-constant ERR-INSUFFICIENT-FUNDS (err u406))
(define-constant ERR-INVALID-MAGNITUDE (err u407))
(define-constant ERR-POLICY-NOT-FOUND (err u408))

;; Risk zone levels
(define-constant ZONE-A u1) ;; High Risk
(define-constant ZONE-B u2) ;; Medium Risk 
(define-constant ZONE-C u3) ;; Low Risk

;; Data Variables
(define-data-var contract-admin principal CONTRACT-OWNER)
(define-data-var total-zones uint u0)
(define-data-var base-premium-rate uint u100) ;; Base rate in STX per coverage unit
(define-data-var payout-multiplier uint u10) ;; Payout multiplier for calculations

;; Data Maps

;; Risk zone definitions with geographic boundaries
(define-map risk-zones
  { zone-id: uint }
  {
    zone-type: uint, ;; ZONE-A, ZONE-B, or ZONE-C
    name: (string-ascii 128),
    min-latitude: int,
    max-latitude: int,
    min-longitude: int,
    max-longitude: int,
    base-premium-multiplier: uint, ;; Multiplier for base premium
    min-trigger-magnitude: uint, ;; Minimum magnitude to trigger payouts
    max-payout-amount: uint, ;; Maximum payout per policy
    active: bool,
    created-at: uint
  }
)

;; Magnitude-based payout structures for each zone
(define-map zone-payout-tiers
  { zone-id: uint, magnitude-tier: uint }
  {
    min-magnitude: uint, ;; Minimum magnitude for this tier
    max-magnitude: uint, ;; Maximum magnitude for this tier
    payout-percentage: uint, ;; Percentage of coverage to pay out (0-100)
    tier-multiplier: uint ;; Additional multiplier for this tier
  }
)

;; Policy coverage information
(define-map policy-coverage
  { policy-holder: principal, zone-id: uint }
  {
    coverage-amount: uint,
    premium-paid: uint,
    policy-start: uint,
    policy-expiry: uint,
    active: bool,
    claims-count: uint,
    total-payouts: uint
  }
)

;; Zone statistics and analytics
(define-map zone-statistics
  { zone-id: uint }
  {
    total-policies: uint,
    total-premiums-collected: uint,
    total-payouts-made: uint,
    active-policies: uint,
    last-earthquake-payout: uint
  }
)

;; Payout calculations cache
(define-map payout-calculations
  { earthquake-id: (string-ascii 64), zone-id: uint }
  {
    calculated-payout: uint,
    magnitude: uint,
    calculation-timestamp: uint,
    payout-tier: uint
  }
)

;; Public Functions

;; Define a new risk zone
(define-public (define-risk-zone
    (zone-type uint)
    (name (string-ascii 128))
    (min-latitude int)
    (max-latitude int)
    (min-longitude int)
    (max-longitude int)
    (base-premium-multiplier uint)
    (min-trigger-magnitude uint)
    (max-payout-amount uint)
  )
  (let (
    (new-zone-id (+ (var-get total-zones) u1))
  )
    ;; Only admin can define zones
    (asserts! (is-eq tx-sender (var-get contract-admin)) ERR-UNAUTHORIZED)
    
    ;; Validate zone type
    (asserts! (or (is-eq zone-type ZONE-A) (or (is-eq zone-type ZONE-B) (is-eq zone-type ZONE-C))) ERR-INVALID-ZONE)
    
    ;; Validate coordinate ranges
    (asserts! (and (< min-latitude max-latitude) (< min-longitude max-longitude)) ERR-INVALID-PARAMETERS)
    (asserts! (and (>= min-latitude -900000) (<= max-latitude 900000)) ERR-INVALID-PARAMETERS)
    (asserts! (and (>= min-longitude -1800000) (<= max-longitude 1800000)) ERR-INVALID-PARAMETERS)
    
    ;; Validate other parameters
    (asserts! (and (> base-premium-multiplier u0) (<= base-premium-multiplier u1000)) ERR-INVALID-PARAMETERS)
    (asserts! (and (>= min-trigger-magnitude u10) (<= min-trigger-magnitude u100)) ERR-INVALID-MAGNITUDE)
    (asserts! (> max-payout-amount u0) ERR-INVALID-PARAMETERS)
    
    ;; Create the zone
    (map-set risk-zones
      { zone-id: new-zone-id }
      {
        zone-type: zone-type,
        name: name,
        min-latitude: min-latitude,
        max-latitude: max-latitude,
        min-longitude: min-longitude,
        max-longitude: max-longitude,
        base-premium-multiplier: base-premium-multiplier,
        min-trigger-magnitude: min-trigger-magnitude,
        max-payout-amount: max-payout-amount,
        active: true,
        created-at: stacks-block-height
      }
    )
    
    ;; Initialize zone statistics
    (map-set zone-statistics
      { zone-id: new-zone-id }
      {
        total-policies: u0,
        total-premiums-collected: u0,
        total-payouts-made: u0,
        active-policies: u0,
        last-earthquake-payout: u0
      }
    )
    
    ;; Initialize default payout tiers for the zone
    (setup-default-payout-tiers new-zone-id zone-type)
    
    ;; Update total zones count
    (var-set total-zones new-zone-id)
    
    (ok new-zone-id)
  )
)

;; Calculate payout amount based on earthquake intensity and zone
(define-public (calculate-payout
    (earthquake-id (string-ascii 64))
    (zone-id uint)
    (magnitude uint)
    (policy-coverage-amount uint)
  )
  (let (
    (zone-info (unwrap! (map-get? risk-zones { zone-id: zone-id }) ERR-ZONE-NOT-FOUND))
    (payout-tier (get-magnitude-payout-tier zone-id magnitude))
  )
    ;; Validate earthquake magnitude meets minimum threshold
    (asserts! (>= magnitude (get min-trigger-magnitude zone-info)) (ok u0))
    
    ;; Validate magnitude is reasonable
    (asserts! (and (>= magnitude u10) (<= magnitude u100)) ERR-INVALID-MAGNITUDE)
    
    (match payout-tier
      tier-info
      (let (
        (payout-percentage (get payout-percentage tier-info))
        (tier-multiplier (get tier-multiplier tier-info))
        (calculated-amount (* (/ (* policy-coverage-amount payout-percentage) u100) tier-multiplier))
        (final-payout (if (<= calculated-amount (get max-payout-amount zone-info))
                         calculated-amount
                         (get max-payout-amount zone-info)))
      )
        ;; Cache the calculation
        (map-set payout-calculations
          { earthquake-id: earthquake-id, zone-id: zone-id }
          {
            calculated-payout: final-payout,
            magnitude: magnitude,
            calculation-timestamp: stacks-block-height,
            payout-tier: (get magnitude-tier tier-info)
          }
        )
        
        (ok final-payout)
      )
      (ok u0) ;; No payout tier found
    )
  )
)

;; Update zone parameters
(define-public (update-zone-parameters
    (zone-id uint)
    (base-premium-multiplier uint)
    (min-trigger-magnitude uint)
    (max-payout-amount uint)
  )
  (let (
    (zone-info (unwrap! (map-get? risk-zones { zone-id: zone-id }) ERR-ZONE-NOT-FOUND))
  )
    ;; Only admin can update zone parameters
    (asserts! (is-eq tx-sender (var-get contract-admin)) ERR-UNAUTHORIZED)
    
    ;; Validate parameters
    (asserts! (and (> base-premium-multiplier u0) (<= base-premium-multiplier u1000)) ERR-INVALID-PARAMETERS)
    (asserts! (and (>= min-trigger-magnitude u10) (<= min-trigger-magnitude u100)) ERR-INVALID-MAGNITUDE)
    (asserts! (> max-payout-amount u0) ERR-INVALID-PARAMETERS)
    
    ;; Update zone parameters
    (map-set risk-zones
      { zone-id: zone-id }
      (merge zone-info {
        base-premium-multiplier: base-premium-multiplier,
        min-trigger-magnitude: min-trigger-magnitude,
        max-payout-amount: max-payout-amount
      })
    )
    
    (ok true)
  )
)

;; Set custom payout tier for a zone
(define-public (set-payout-tier
    (zone-id uint)
    (tier uint)
    (min-magnitude uint)
    (max-magnitude uint)
    (payout-percentage uint)
    (tier-multiplier uint)
  )
  (begin
    ;; Only admin can set payout tiers
    (asserts! (is-eq tx-sender (var-get contract-admin)) ERR-UNAUTHORIZED)
    
    ;; Validate zone exists
    (asserts! (is-some (map-get? risk-zones { zone-id: zone-id })) ERR-ZONE-NOT-FOUND)
    
    ;; Validate parameters
    (asserts! (< min-magnitude max-magnitude) ERR-INVALID-PARAMETERS)
    (asserts! (and (>= min-magnitude u10) (<= max-magnitude u100)) ERR-INVALID-MAGNITUDE)
    (asserts! (and (>= payout-percentage u0) (<= payout-percentage u100)) ERR-INVALID-PARAMETERS)
    (asserts! (and (>= tier-multiplier u1) (<= tier-multiplier u100)) ERR-INVALID-PARAMETERS)
    
    ;; Set payout tier
    (map-set zone-payout-tiers
      { zone-id: zone-id, magnitude-tier: tier }
      {
        min-magnitude: min-magnitude,
        max-magnitude: max-magnitude,
        payout-percentage: payout-percentage,
        tier-multiplier: tier-multiplier
      }
    )
    
    (ok true)
  )
)

;; Update base premium rate
(define-public (update-base-premium-rate (new-rate uint))
  (begin
    ;; Only admin can update base premium rate
    (asserts! (is-eq tx-sender (var-get contract-admin)) ERR-UNAUTHORIZED)
    
    ;; Validate rate is reasonable
    (asserts! (and (> new-rate u0) (<= new-rate u10000)) ERR-INVALID-PARAMETERS)
    
    ;; Update base premium rate
    (var-set base-premium-rate new-rate)
    
    (ok true)
  )
)

;; Read-only Functions

;; Get zone information
(define-read-only (get-zone-info (zone-id uint))
  (map-get? risk-zones { zone-id: zone-id })
)

;; Get zone payout tier
(define-read-only (get-zone-payout-tier (zone-id uint) (tier uint))
  (map-get? zone-payout-tiers { zone-id: zone-id, magnitude-tier: tier })
)

;; Get policy coverage
(define-read-only (get-policy-coverage (policy-holder principal) (zone-id uint))
  (map-get? policy-coverage { policy-holder: policy-holder, zone-id: zone-id })
)

;; Get zone statistics
(define-read-only (get-zone-statistics (zone-id uint))
  (map-get? zone-statistics { zone-id: zone-id })
)

;; Get cached payout calculation
(define-read-only (get-payout-calculation (earthquake-id (string-ascii 64)) (zone-id uint))
  (map-get? payout-calculations { earthquake-id: earthquake-id, zone-id: zone-id })
)

;; Calculate premium for coverage amount in a zone
(define-read-only (calculate-premium (zone-id uint) (coverage-amount uint))
  (match (map-get? risk-zones { zone-id: zone-id })
    zone-info
    (let (
      (base-premium (* coverage-amount (var-get base-premium-rate)))
      (zone-multiplier (get base-premium-multiplier zone-info))
      (final-premium (/ (* base-premium zone-multiplier) u100))
    )
      (ok final-premium)
    )
    (err ERR-ZONE-NOT-FOUND)
  )
)

;; Check if coordinates fall within a zone
(define-read-only (is-in-zone (zone-id uint) (latitude int) (longitude int))
  (match (map-get? risk-zones { zone-id: zone-id })
    zone-info
    (and
      (and (>= latitude (get min-latitude zone-info)) (<= latitude (get max-latitude zone-info)))
      (and (>= longitude (get min-longitude zone-info)) (<= longitude (get max-longitude zone-info)))
      (get active zone-info)
    )
    false
  )
)

;; Get total zones count
(define-read-only (get-total-zones)
  (var-get total-zones)
)

;; Get base premium rate
(define-read-only (get-base-premium-rate)
  (var-get base-premium-rate)
)

;; Get contract admin
(define-read-only (get-contract-admin)
  (var-get contract-admin)
)

;; Private Functions

;; Setup default payout tiers for a new zone
(define-private (setup-default-payout-tiers (zone-id uint) (zone-type uint))
  (begin
    ;; Tier 1: Moderate earthquakes (3.0-5.0)
    (map-set zone-payout-tiers
      { zone-id: zone-id, magnitude-tier: u1 }
      { min-magnitude: u30, max-magnitude: u50, payout-percentage: u25, tier-multiplier: u1 }
    )
    
    ;; Tier 2: Strong earthquakes (5.1-6.5)
    (map-set zone-payout-tiers
      { zone-id: zone-id, magnitude-tier: u2 }
      { min-magnitude: u51, max-magnitude: u65, payout-percentage: u50, tier-multiplier: u1 }
    )
    
    ;; Tier 3: Major earthquakes (6.6-7.5)
    (map-set zone-payout-tiers
      { zone-id: zone-id, magnitude-tier: u3 }
      { min-magnitude: u66, max-magnitude: u75, payout-percentage: u75, tier-multiplier: u1 }
    )
    
    ;; Tier 4: Great earthquakes (7.6+)
    (map-set zone-payout-tiers
      { zone-id: zone-id, magnitude-tier: u4 }
      { min-magnitude: u76, max-magnitude: u100, payout-percentage: u100, tier-multiplier: u1 }
    )
  )
)

;; Get magnitude payout tier for a zone
(define-private (get-magnitude-payout-tier (zone-id uint) (magnitude uint))
  (let (
    (tier1 (map-get? zone-payout-tiers { zone-id: zone-id, magnitude-tier: u1 }))
    (tier2 (map-get? zone-payout-tiers { zone-id: zone-id, magnitude-tier: u2 }))
    (tier3 (map-get? zone-payout-tiers { zone-id: zone-id, magnitude-tier: u3 }))
    (tier4 (map-get? zone-payout-tiers { zone-id: zone-id, magnitude-tier: u4 }))
  )
    (if (and (is-some tier1) 
             (and (>= magnitude (get min-magnitude (unwrap-panic tier1)))
                  (<= magnitude (get max-magnitude (unwrap-panic tier1)))))
      (some (merge (unwrap-panic tier1) { magnitude-tier: u1 }))
      (if (and (is-some tier2)
               (and (>= magnitude (get min-magnitude (unwrap-panic tier2)))
                    (<= magnitude (get max-magnitude (unwrap-panic tier2)))))
        (some (merge (unwrap-panic tier2) { magnitude-tier: u2 }))
        (if (and (is-some tier3)
                 (and (>= magnitude (get min-magnitude (unwrap-panic tier3)))
                      (<= magnitude (get max-magnitude (unwrap-panic tier3)))))
          (some (merge (unwrap-panic tier3) { magnitude-tier: u3 }))
          (if (and (is-some tier4)
                   (and (>= magnitude (get min-magnitude (unwrap-panic tier4)))
                        (<= magnitude (get max-magnitude (unwrap-panic tier4)))))
            (some (merge (unwrap-panic tier4) { magnitude-tier: u4 }))
            none
          )
        )
      )
    )
  )
)

;; title: zone-based-payout-calculator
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

