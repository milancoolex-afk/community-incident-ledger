;; Community Incident Ledger Smart Contract
;; A decentralized system for reporting and verifying neighborhood incidents

;; Constants
(define-constant contract-owner tx-sender)
(define-constant err-owner-only (err u100))
(define-constant err-not-found (err u101))
(define-constant err-unauthorized (err u102))
(define-constant err-already-verified (err u103))
(define-constant err-invalid-status (err u104))
(define-constant err-already-validator (err u105))
(define-constant err-not-validator (err u106))
(define-constant err-invalid-severity (err u107))
(define-constant err-already-disputed (err u108))
(define-constant err-cannot-dispute (err u109))
(define-constant err-invalid-input (err u110))

;; Status constants
(define-constant status-pending u1)
(define-constant status-verified u2)
(define-constant status-disputed u3)
(define-constant status-resolved u4)
(define-constant status-rejected u5)

;; Severity levels
(define-constant severity-low u1)
(define-constant severity-medium u2)
(define-constant severity-high u3)
(define-constant severity-critical u4)

;; Data Variables
(define-data-var incident-counter uint u0)
(define-data-var validator-counter uint u0)
(define-data-var evidence-counter uint u0)
(define-data-var verification-threshold uint u2)

;; Data Maps
(define-map incidents
  uint
  {
    reporter: principal,
    location: (string-ascii 100),
    category: (string-ascii 50),
    description: (string-utf8 500),
    severity: uint,
    timestamp: uint,
    status: uint,
    verification-count: uint,
    dispute-count: uint,
    resolved-by: (optional principal)
  }
)

(define-map validators
  principal
  {
    registered-at: uint,
    verified-count: uint,
    disputed-count: uint,
    reputation-score: uint,
    is-active: bool
  }
)

(define-map incident-verifications
  { incident-id: uint, validator: principal }
  {
    verified-at: uint,
    notes: (string-utf8 200)
  }
)

(define-map incident-evidence
  uint
  {
    incident-id: uint,
    submitted-by: principal,
    evidence-hash: (string-ascii 64),
    description: (string-utf8 200),
    timestamp: uint
  }
)

(define-map location-incidents
  (string-ascii 100)
  (list 100 uint)
)

(define-map category-incidents
  (string-ascii 50)
  (list 100 uint)
)

(define-map reporter-incidents
  principal
  (list 100 uint)
)

;; Private Functions
(define-private (is-validator (account principal))
  (match (map-get? validators account)
    validator (get is-active validator)
    false
  )
)

(define-private (add-to-location-list (location (string-ascii 100)) (incident-id uint))
  (let
    (
      (current-list (default-to (list) (map-get? location-incidents location)))
    )
    (map-set location-incidents location (unwrap-panic (as-max-len? (append current-list incident-id) u100)))
  )
)

(define-private (add-to-category-list (category (string-ascii 50)) (incident-id uint))
  (let
    (
      (current-list (default-to (list) (map-get? category-incidents category)))
    )
    (map-set category-incidents category (unwrap-panic (as-max-len? (append current-list incident-id) u100)))
  )
)

(define-private (add-to-reporter-list (reporter principal) (incident-id uint))
  (let
    (
      (current-list (default-to (list) (map-get? reporter-incidents reporter)))
    )
    (map-set reporter-incidents reporter (unwrap-panic (as-max-len? (append current-list incident-id) u100)))
  )
)

(define-private (validate-severity (severity uint))
  (and (>= severity severity-low) (<= severity severity-critical))
)

(define-private (calculate-reputation (verified uint) (disputed uint))
  (if (is-eq (+ verified disputed) u0)
    u100
    (/ (* verified u100) (+ verified disputed))
  )
)

;; Public Functions

;; Register as a validator
(define-public (register-validator)
  (let
    (
      (caller tx-sender)
    )
    (asserts! (is-none (map-get? validators caller)) err-already-validator)
    (map-set validators caller {
      registered-at: burn-block-height,
      verified-count: u0,
      disputed-count: u0,
      reputation-score: u100,
      is-active: true
    })
    (var-set validator-counter (+ (var-get validator-counter) u1))
    (ok true)
  )
)

;; Deactivate a validator (owner only)
(define-public (deactivate-validator (validator principal))
  (begin
    (asserts! (is-eq tx-sender contract-owner) err-owner-only)
    (asserts! (is-some (map-get? validators validator)) err-not-found)
    (match (map-get? validators validator)
      val (begin
        (map-set validators validator (merge val { is-active: false }))
        (ok true)
      )
      err-not-found
    )
  )
)

;; Report a new incident
(define-public (report-incident 
    (location (string-ascii 100)) 
    (category (string-ascii 50)) 
    (description (string-utf8 500)) 
    (severity uint))
  (let
    (
      (incident-id (+ (var-get incident-counter) u1))
      (caller tx-sender)
    )
    (asserts! (validate-severity severity) err-invalid-severity)
    (asserts! (> (len location) u0) err-invalid-input)
    (asserts! (> (len category) u0) err-invalid-input)
    (asserts! (> (len description) u0) err-invalid-input)
    
    (map-set incidents incident-id {
      reporter: caller,
      location: location,
      category: category,
      description: description,
      severity: severity,
      timestamp: burn-block-height,
      status: status-pending,
      verification-count: u0,
      dispute-count: u0,
      resolved-by: none
    })
    
    (add-to-location-list location incident-id)
    (add-to-category-list category incident-id)
    (add-to-reporter-list caller incident-id)
    
    (var-set incident-counter incident-id)
    (ok incident-id)
  )
)

;; Verify an incident
(define-public (verify-incident (incident-id uint) (notes (string-utf8 200)))
  (let
    (
      (caller tx-sender)
      (incident (unwrap! (map-get? incidents incident-id) err-not-found))
      (validator-info (unwrap! (map-get? validators caller) err-not-validator))
    )
    (asserts! (get is-active validator-info) err-unauthorized)
    (asserts! (is-eq (get status incident) status-pending) err-already-verified)
    (asserts! (is-none (map-get? incident-verifications { incident-id: incident-id, validator: caller })) err-already-verified)
    
    (map-set incident-verifications 
      { incident-id: incident-id, validator: caller }
      {
        verified-at: burn-block-height,
        notes: notes
      }
    )
    
    (let
      (
        (new-verification-count (+ (get verification-count incident) u1))
      )
      (map-set incidents incident-id (merge incident { verification-count: new-verification-count }))
      
      (if (>= new-verification-count (var-get verification-threshold))
        (map-set incidents incident-id (merge incident { 
          verification-count: new-verification-count,
          status: status-verified 
        }))
        true
      )
    )
    
    (map-set validators caller (merge validator-info {
      verified-count: (+ (get verified-count validator-info) u1),
      reputation-score: (calculate-reputation 
        (+ (get verified-count validator-info) u1) 
        (get disputed-count validator-info)
      )
    }))
    
    (ok true)
  )
)

;; Dispute an incident
(define-public (dispute-incident (incident-id uint) (reason (string-utf8 200)))
  (let
    (
      (incident (unwrap! (map-get? incidents incident-id) err-not-found))
    )
    (asserts! (is-eq (get status incident) status-verified) err-cannot-dispute)
    (asserts! (not (is-eq (get reporter incident) tx-sender)) err-unauthorized)
    
    (map-set incidents incident-id (merge incident {
      status: status-disputed,
      dispute-count: (+ (get dispute-count incident) u1)
    }))
    
    (ok true)
  )
)

;; Resolve an incident (owner or validator only)
(define-public (resolve-incident (incident-id uint) (final-status uint))
  (let
    (
      (incident (unwrap! (map-get? incidents incident-id) err-not-found))
      (caller tx-sender)
    )
    (asserts! (or (is-eq caller contract-owner) (is-validator caller)) err-unauthorized)
    (asserts! (is-eq (get status incident) status-disputed) err-invalid-status)
    (asserts! (or (is-eq final-status status-verified) (is-eq final-status status-rejected)) err-invalid-status)
    
    (map-set incidents incident-id (merge incident {
      status: status-resolved,
      resolved-by: (some caller)
    }))
    
    (ok true)
  )
)

;; Attach evidence to an incident
(define-public (attach-evidence 
    (incident-id uint) 
    (evidence-hash (string-ascii 64)) 
    (description (string-utf8 200)))
  (let
    (
      (evidence-id (+ (var-get evidence-counter) u1))
      (incident (unwrap! (map-get? incidents incident-id) err-not-found))
    )
    (asserts! (> (len evidence-hash) u0) err-invalid-input)
    (asserts! (> (len description) u0) err-invalid-input)
    
    (map-set incident-evidence evidence-id {
      incident-id: incident-id,
      submitted-by: tx-sender,
      evidence-hash: evidence-hash,
      description: description,
      timestamp: burn-block-height
    })
    
    (var-set evidence-counter evidence-id)
    (ok evidence-id)
  )
)

;; Update verification threshold (owner only)
(define-public (set-verification-threshold (new-threshold uint))
  (begin
    (asserts! (is-eq tx-sender contract-owner) err-owner-only)
    (asserts! (> new-threshold u0) err-invalid-input)
    (var-set verification-threshold new-threshold)
    (ok true)
  )
)

;; Read-Only Functions

;; Get incident details
(define-read-only (get-incident (incident-id uint))
  (ok (map-get? incidents incident-id))
)

;; Get validator information
(define-read-only (get-validator (validator principal))
  (ok (map-get? validators validator))
)

;; Get incident verification details
(define-read-only (get-incident-verification (incident-id uint) (validator principal))
  (ok (map-get? incident-verifications { incident-id: incident-id, validator: validator }))
)

;; Get evidence details
(define-read-only (get-evidence (evidence-id uint))
  (ok (map-get? incident-evidence evidence-id))
)

;; Get incidents by location
(define-read-only (get-incidents-by-location (location (string-ascii 100)))
  (ok (map-get? location-incidents location))
)

;; Get incidents by category
(define-read-only (get-incidents-by-category (category (string-ascii 50)))
  (ok (map-get? category-incidents category))
)

;; Get incidents by reporter
(define-read-only (get-incidents-by-reporter (reporter principal))
  (ok (map-get? reporter-incidents reporter))
)

;; Get total incidents
(define-read-only (get-total-incidents)
  (ok (var-get incident-counter))
)

;; Get total validators
(define-read-only (get-total-validators)
  (ok (var-get validator-counter))
)

;; Get verification threshold
(define-read-only (get-verification-threshold)
  (ok (var-get verification-threshold))
)

;; Get validator stats
(define-read-only (get-validator-stats (validator principal))
  (match (map-get? validators validator)
    val (ok {
      verified-count: (get verified-count val),
      disputed-count: (get disputed-count val),
      reputation-score: (get reputation-score val),
      is-active: (get is-active val)
    })
    err-not-found
  )
)

;; Check if address is validator
(define-read-only (check-validator-status (account principal))
  (ok (is-validator account))
)

;; Get incident status
(define-read-only (get-incident-status (incident-id uint))
  (match (map-get? incidents incident-id)
    incident (ok (get status incident))
    err-not-found
  )
)

;; Get incidents count by severity
(define-read-only (get-incident-severity (incident-id uint))
  (match (map-get? incidents incident-id)
    incident (ok (get severity incident))
    err-not-found
  )
)

;; Get contract owner
(define-read-only (get-contract-owner)
  (ok contract-owner)
)

;; Get total evidence count
(define-read-only (get-total-evidence)
  (ok (var-get evidence-counter))
)

;; title: incident-ledger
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

