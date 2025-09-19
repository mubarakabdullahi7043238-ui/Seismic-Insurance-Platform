;; Seismic Data Oracle Contract
;; USGS earthquake data integration for magnitude and location verification

;; Constants
(define-constant CONTRACT-OWNER tx-sender)
(define-constant ERR-UNAUTHORIZED (err u401))
(define-constant ERR-INVALID-DATA (err u402))
(define-constant ERR-EARTHQUAKE-EXISTS (err u403))
(define-constant ERR-EARTHQUAKE-NOT-FOUND (err u404))
(define-constant ERR-INVALID-MAGNITUDE (err u405))
(define-constant ERR-INVALID-COORDINATES (err u406))

;; Data Variables
(define-data-var oracle-admin principal CONTRACT-OWNER)
(define-data-var earthquake-counter uint u0)
(define-data-var min-magnitude uint u30) ;; Minimum magnitude 3.0 (scaled by 10)
(define-data-var verification-threshold uint u3) ;; Number of confirmations needed

;; Data Maps
(define-map earthquakes
  { earthquake-id: (string-ascii 64) }
  {
    magnitude: uint,
    latitude: int,
    longitude: int,
    depth: uint,
    timestamp: uint,
    location: (string-ascii 256),
    verified: bool,
    verification-count: uint,
    block-height: uint
  }
)

(define-map earthquake-verifications
  { earthquake-id: (string-ascii 64), verifier: principal }
  { verified-at: uint }
)

(define-map authorized-oracles
  { oracle: principal }
  { active: bool, added-at: uint }
)

(define-map daily-earthquake-count
  { date: uint }
  { count: uint }
)

;; Public Functions

;; Submit new earthquake data from USGS
(define-public (submit-earthquake-data 
    (earthquake-id (string-ascii 64))
    (magnitude uint)
    (latitude int)
    (longitude int)
    (depth uint)
    (location (string-ascii 256))
  )
  (begin
    ;; Validate caller is authorized oracle
    (asserts! (is-authorized-oracle tx-sender) ERR-UNAUTHORIZED)
    
    ;; Validate earthquake doesn't already exist
    (asserts! (is-none (map-get? earthquakes { earthquake-id: earthquake-id })) ERR-EARTHQUAKE-EXISTS)
    
    ;; Validate magnitude is within reasonable range (1.0 to 10.0)
    (asserts! (and (>= magnitude u10) (<= magnitude u100)) ERR-INVALID-MAGNITUDE)
    
    ;; Validate coordinates are within valid ranges
    (asserts! (and (>= latitude -900000) (<= latitude 900000)) ERR-INVALID-COORDINATES) ;; -90.0000 to 90.0000
    (asserts! (and (>= longitude -1800000) (<= longitude 1800000)) ERR-INVALID-COORDINATES) ;; -180.0000 to 180.0000
    
    ;; Store earthquake data
    (map-set earthquakes
      { earthquake-id: earthquake-id }
      {
        magnitude: magnitude,
        latitude: latitude,
        longitude: longitude,
        depth: depth,
        timestamp: stacks-block-height,
        location: location,
        verified: false,
        verification-count: u1,
        block-height: stacks-block-height
      }
    )
    
    ;; Record the initial verification
    (map-set earthquake-verifications
      { earthquake-id: earthquake-id, verifier: tx-sender }
      { verified-at: stacks-block-height }
    )
    
    ;; Increment earthquake counter
    (var-set earthquake-counter (+ (var-get earthquake-counter) u1))
    
    ;; Update daily count
    (update-daily-count)
    
    (ok true)
  )
)

;; Verify earthquake data by additional oracles
(define-public (verify-earthquake (earthquake-id (string-ascii 64)))
  (let (
    (earthquake-data (unwrap! (map-get? earthquakes { earthquake-id: earthquake-id }) ERR-EARTHQUAKE-NOT-FOUND))
    (current-verification-count (get verification-count earthquake-data))
  )
    ;; Validate caller is authorized oracle
    (asserts! (is-authorized-oracle tx-sender) ERR-UNAUTHORIZED)
    
    ;; Check if this oracle hasn't already verified this earthquake
    (asserts! (is-none (map-get? earthquake-verifications 
      { earthquake-id: earthquake-id, verifier: tx-sender })) ERR-INVALID-DATA)
    
    ;; Record verification
    (map-set earthquake-verifications
      { earthquake-id: earthquake-id, verifier: tx-sender }
      { verified-at: stacks-block-height }
    )
    
    ;; Update earthquake verification count
    (let ((new-verification-count (+ current-verification-count u1)))
      (map-set earthquakes
        { earthquake-id: earthquake-id }
        (merge earthquake-data {
          verification-count: new-verification-count,
          verified: (>= new-verification-count (var-get verification-threshold))
        })
      )
    )
    
    (ok true)
  )
)

;; Add authorized oracle
(define-public (add-authorized-oracle (oracle principal))
  (begin
    ;; Only admin can add oracles
    (asserts! (is-eq tx-sender (var-get oracle-admin)) ERR-UNAUTHORIZED)
    
    ;; Add oracle to authorized list
    (map-set authorized-oracles
      { oracle: oracle }
      { active: true, added-at: stacks-block-height }
    )
    
    (ok true)
  )
)

;; Remove authorized oracle
(define-public (remove-authorized-oracle (oracle principal))
  (begin
    ;; Only admin can remove oracles
    (asserts! (is-eq tx-sender (var-get oracle-admin)) ERR-UNAUTHORIZED)
    
    ;; Remove oracle from authorized list
    (map-delete authorized-oracles { oracle: oracle })
    
    (ok true)
  )
)

;; Update minimum magnitude threshold
(define-public (update-min-magnitude (new-magnitude uint))
  (begin
    ;; Only admin can update settings
    (asserts! (is-eq tx-sender (var-get oracle-admin)) ERR-UNAUTHORIZED)
    
    ;; Validate magnitude is reasonable (1.0 to 10.0)
    (asserts! (and (>= new-magnitude u10) (<= new-magnitude u100)) ERR-INVALID-MAGNITUDE)
    
    ;; Update minimum magnitude
    (var-set min-magnitude new-magnitude)
    
    (ok true)
  )
)

;; Update verification threshold
(define-public (update-verification-threshold (new-threshold uint))
  (begin
    ;; Only admin can update settings
    (asserts! (is-eq tx-sender (var-get oracle-admin)) ERR-UNAUTHORIZED)
    
    ;; Validate threshold is reasonable (1 to 10)
    (asserts! (and (>= new-threshold u1) (<= new-threshold u10)) ERR-INVALID-DATA)
    
    ;; Update verification threshold
    (var-set verification-threshold new-threshold)
    
    (ok true)
  )
)

;; Read-only Functions

;; Get earthquake information by ID
(define-read-only (get-earthquake-info (earthquake-id (string-ascii 64)))
  (map-get? earthquakes { earthquake-id: earthquake-id })
)

;; Get verification status
(define-read-only (get-verification-status (earthquake-id (string-ascii 64)))
  (match (map-get? earthquakes { earthquake-id: earthquake-id })
    earthquake-data (ok {
      verified: (get verified earthquake-data),
      verification-count: (get verification-count earthquake-data),
      required-verifications: (var-get verification-threshold)
    })
    (err ERR-EARTHQUAKE-NOT-FOUND)
  )
)

;; Check if oracle is authorized
(define-read-only (is-authorized-oracle (oracle principal))
  (match (map-get? authorized-oracles { oracle: oracle })
    oracle-info (get active oracle-info)
    false
  )
)

;; Get earthquake count
(define-read-only (get-earthquake-count)
  (var-get earthquake-counter)
)

;; Get minimum magnitude threshold
(define-read-only (get-min-magnitude)
  (var-get min-magnitude)
)

;; Get verification threshold
(define-read-only (get-verification-threshold)
  (var-get verification-threshold)
)

;; Get daily earthquake count
(define-read-only (get-daily-earthquake-count (date uint))
  (default-to u0 (get count (map-get? daily-earthquake-count { date: date })))
)

;; Check if earthquake meets minimum magnitude
(define-read-only (meets-magnitude-threshold (earthquake-id (string-ascii 64)))
  (match (map-get? earthquakes { earthquake-id: earthquake-id })
    earthquake-data (ok (>= (get magnitude earthquake-data) (var-get min-magnitude)))
    (err ERR-EARTHQUAKE-NOT-FOUND)
  )
)

;; Get oracle admin
(define-read-only (get-oracle-admin)
  (var-get oracle-admin)
)

;; Private Functions

;; Update daily earthquake count
(define-private (update-daily-count)
  (let (
    (current-date (/ stacks-block-height u144)) ;; Approximate daily blocks
    (current-count (get-daily-earthquake-count current-date))
  )
    (map-set daily-earthquake-count
      { date: current-date }
      { count: (+ current-count u1) }
    )
  )
)

;; Initialize contract with admin as first authorized oracle
(map-set authorized-oracles
  { oracle: CONTRACT-OWNER }
  { active: true, added-at: u0 }
)

;; title: seismic-data-oracle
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

