;; Green Business Certification System
;; A blockchain-based platform for issuing verifiable environmental certifications

;; Constants
(define-constant contract-owner tx-sender)
(define-constant err-owner-only (err u100))
(define-constant err-not-authorized (err u101))
(define-constant err-already-certified (err u102))
(define-constant err-not-certified (err u103))
(define-constant err-invalid-score (err u104))
(define-constant err-invalid-tier (err u105))
(define-constant err-expired-certification (err u106))
(define-constant err-not-expired (err u107))
(define-constant err-certifier-exists (err u108))
(define-constant err-certifier-not-found (err u109))
(define-constant err-contract-paused (err u110))
(define-constant err-invalid-duration (err u111))
(define-constant err-transfer-failed (err u112))

;; Certification tier constants
(define-constant tier-bronze u1)
(define-constant tier-silver u2)
(define-constant tier-gold u3)
(define-constant tier-platinum u4)

;; Score thresholds
(define-constant bronze-min-score u250)
(define-constant silver-min-score u500)
(define-constant gold-min-score u700)
(define-constant platinum-min-score u900)
(define-constant max-score u1000)

;; Validity periods in blocks (approximate months)
(define-constant bronze-validity u52560)   ;; ~12 months
(define-constant silver-validity u78840)   ;; ~18 months
(define-constant gold-validity u105120)    ;; ~24 months
(define-constant platinum-validity u157680) ;; ~36 months

;; Data Variables
(define-data-var contract-paused bool false)
(define-data-var total-certifications-issued uint u0)
(define-data-var total-active-certifications uint u0)
(define-data-var certification-fee uint u1000000)
(define-data-var renewal-discount uint u20) ;; 20% discount on renewals

;; Data Maps
(define-map certifications
  principal
  {
    tier: uint,
    score: uint,
    issue-height: uint,
    expiry-height: uint,
    is-active: bool,
    certification-count: uint,
    last-updated: uint
  }
)

(define-map authorized-certifiers
  principal
  {
    authorized: bool,
    authorization-height: uint,
    certifications-issued: uint
  }
)

(define-map certification-history
  { business: principal, index: uint }
  {
    tier: uint,
    score: uint,
    issue-height: uint,
    expiry-height: uint,
    action: (string-ascii 20)
  }
)

(define-map tier-statistics
  uint
  {
    total-issued: uint,
    currently-active: uint
  }
)

;; Private Functions

(define-private (is-contract-owner)
  (is-eq tx-sender contract-owner)
)

(define-private (is-authorized-certifier (certifier principal))
  (match (map-get? authorized-certifiers certifier)
    certifier-data (get authorized certifier-data)
    false
  )
)

(define-private (get-validity-period (tier uint))
  (if (is-eq tier tier-bronze)
    bronze-validity
    (if (is-eq tier tier-silver)
      silver-validity
      (if (is-eq tier tier-gold)
        gold-validity
        platinum-validity
      )
    )
  )
)

(define-private (validate-score-for-tier (score uint) (tier uint))
  (if (is-eq tier tier-bronze)
    (and (>= score bronze-min-score) (< score silver-min-score))
    (if (is-eq tier tier-silver)
      (and (>= score silver-min-score) (< score gold-min-score))
      (if (is-eq tier tier-gold)
        (and (>= score gold-min-score) (< score platinum-min-score))
        (and (>= score platinum-min-score) (<= score max-score))
      )
    )
  )
)

(define-private (update-tier-stats (tier uint) (increment bool))
  (let
    (
      (current-stats (default-to 
        { total-issued: u0, currently-active: u0 }
        (map-get? tier-statistics tier)
      ))
    )
    (map-set tier-statistics tier
      {
        total-issued: (if increment
          (+ (get total-issued current-stats) u1)
          (get total-issued current-stats)
        ),
        currently-active: (if increment
          (+ (get currently-active current-stats) u1)
          (- (get currently-active current-stats) u1)
        )
      }
    )
  )
)

(define-private (record-certification-history (business principal) (tier uint) (score uint) (issue-height-val uint) (expiry uint) (action (string-ascii 20)))
  (let
    (
      (cert-count (match (map-get? certifications business)
        cert (get certification-count cert)
        u0
      ))
    )
    (map-set certification-history
      { business: business, index: cert-count }
      {
        tier: tier,
        score: score,
        issue-height: issue-height-val,
        expiry-height: expiry,
        action: action
      }
    )
  )
)

;; Public Functions - Administrative

(define-public (add-certifier (certifier principal))
  (begin
    (asserts! (is-contract-owner) err-owner-only)
    (asserts! (not (is-authorized-certifier certifier)) err-certifier-exists)
    (map-set authorized-certifiers certifier
      {
        authorized: true,
        authorization-height: stacks-block-height,
        certifications-issued: u0
      }
    )
    (ok true)
  )
)

(define-public (remove-certifier (certifier principal))
  (let
    (
      (certifier-data (unwrap-panic (map-get? authorized-certifiers certifier)))
    )
    (asserts! (is-contract-owner) err-owner-only)
    (asserts! (is-authorized-certifier certifier) err-certifier-not-found)
    (map-set authorized-certifiers certifier
      {
        authorized: false,
        authorization-height: stacks-block-height,
        certifications-issued: (get certifications-issued certifier-data)
      }
    )
    (ok true)
  )
)

(define-public (pause-contract)
  (begin
    (asserts! (is-contract-owner) err-owner-only)
    (var-set contract-paused true)
    (ok true)
  )
)

(define-public (unpause-contract)
  (begin
    (asserts! (is-contract-owner) err-owner-only)
    (var-set contract-paused false)
    (ok true)
  )
)

(define-public (update-certification-fee (new-fee uint))
  (begin
    (asserts! (is-contract-owner) err-owner-only)
    (var-set certification-fee new-fee)
    (ok true)
  )
)

;; Public Functions - Certification Management

(define-public (issue-certification (business principal) (tier uint) (score uint))
  (let
    (
      (validity-period (get-validity-period tier))
      (expiry-height (+ stacks-block-height validity-period))
      (existing-cert (map-get? certifications business))
    )
    (asserts! (not (var-get contract-paused)) err-contract-paused)
    (asserts! (is-authorized-certifier tx-sender) err-not-authorized)
    (asserts! (is-none existing-cert) err-already-certified)
    (asserts! (and (>= tier tier-bronze) (<= tier tier-platinum)) err-invalid-tier)
    (asserts! (and (>= score u0) (<= score max-score)) err-invalid-score)
    (asserts! (validate-score-for-tier score tier) err-invalid-score)
    
    (map-set certifications business
      {
        tier: tier,
        score: score,
        issue-height: stacks-block-height,
        expiry-height: expiry-height,
        is-active: true,
        certification-count: u1,
        last-updated: stacks-block-height
      }
    )
    
    (var-set total-certifications-issued (+ (var-get total-certifications-issued) u1))
    (var-set total-active-certifications (+ (var-get total-active-certifications) u1))
    (update-tier-stats tier true)
    (record-certification-history business tier score stacks-block-height expiry-height "issued")
    
    (map-set authorized-certifiers tx-sender
      {
        authorized: true,
        authorization-height: (get authorization-height 
          (unwrap-panic (map-get? authorized-certifiers tx-sender))
        ),
        certifications-issued: (+ 
          (get certifications-issued 
            (unwrap-panic (map-get? authorized-certifiers tx-sender))
          )
          u1
        )
      }
    )
    
    (ok true)
  )
)

(define-public (renew-certification (business principal) (new-score uint))
  (let
    (
      (cert (unwrap! (map-get? certifications business) err-not-certified))
      (current-tier (get tier cert))
      (validity-period (get-validity-period current-tier))
      (new-expiry (+ stacks-block-height validity-period))
    )
    (asserts! (not (var-get contract-paused)) err-contract-paused)
    (asserts! (is-authorized-certifier tx-sender) err-not-authorized)
    (asserts! (get is-active cert) err-not-certified)
    (asserts! (and (>= new-score u0) (<= new-score max-score)) err-invalid-score)
    (asserts! (validate-score-for-tier new-score current-tier) err-invalid-score)
    
    (map-set certifications business
      {
        tier: current-tier,
        score: new-score,
        issue-height: stacks-block-height,
        expiry-height: new-expiry,
        is-active: true,
        certification-count: (+ (get certification-count cert) u1),
        last-updated: stacks-block-height
      }
    )
    
    (record-certification-history business current-tier new-score stacks-block-height new-expiry "renewed")
    (ok true)
  )
)

(define-public (upgrade-certification (business principal) (new-tier uint) (new-score uint))
  (let
    (
      (cert (unwrap! (map-get? certifications business) err-not-certified))
      (current-tier (get tier cert))
      (validity-period (get-validity-period new-tier))
      (new-expiry (+ stacks-block-height validity-period))
    )
    (asserts! (not (var-get contract-paused)) err-contract-paused)
    (asserts! (is-authorized-certifier tx-sender) err-not-authorized)
    (asserts! (get is-active cert) err-not-certified)
    (asserts! (> new-tier current-tier) err-invalid-tier)
    (asserts! (<= new-tier tier-platinum) err-invalid-tier)
    (asserts! (validate-score-for-tier new-score new-tier) err-invalid-score)
    
    (update-tier-stats current-tier false)
    (update-tier-stats new-tier true)
    
    (map-set certifications business
      {
        tier: new-tier,
        score: new-score,
        issue-height: stacks-block-height,
        expiry-height: new-expiry,
        is-active: true,
        certification-count: (+ (get certification-count cert) u1),
        last-updated: stacks-block-height
      }
    )
    
    (record-certification-history business new-tier new-score stacks-block-height new-expiry "upgraded")
    (ok true)
  )
)

(define-public (revoke-certification (business principal))
  (let
    (
      (cert (unwrap! (map-get? certifications business) err-not-certified))
    )
    (asserts! (is-authorized-certifier tx-sender) err-not-authorized)
    (asserts! (get is-active cert) err-not-certified)
    
    (map-set certifications business
      (merge cert { is-active: false, last-updated: stacks-block-height })
    )
    
    (var-set total-active-certifications (- (var-get total-active-certifications) u1))
    (update-tier-stats (get tier cert) false)
    (record-certification-history business (get tier cert) (get score cert) stacks-block-height (get expiry-height cert) "revoked")
    
    (ok true)
  )
)

(define-public (transfer-certification (from principal) (to principal))
  (let
    (
      (cert (unwrap! (map-get? certifications from) err-not-certified))
    )
    (asserts! (is-eq tx-sender from) err-not-authorized)
    (asserts! (get is-active cert) err-not-certified)
    (asserts! (is-none (map-get? certifications to)) err-already-certified)
    
    (map-set certifications to cert)
    (map-delete certifications from)
    
    (record-certification-history to (get tier cert) (get score cert) stacks-block-height (get expiry-height cert) "transferred")
    (ok true)
  )
)

;; Read-only Functions

(define-read-only (get-certification (business principal))
  (map-get? certifications business)
)

(define-read-only (is-certified (business principal))
  (match (map-get? certifications business)
    cert (and (get is-active cert) (>= (get expiry-height cert) stacks-block-height))
    false
  )
)

(define-read-only (get-certification-tier (business principal))
  (match (map-get? certifications business)
    cert (if (and (get is-active cert) (>= (get expiry-height cert) stacks-block-height))
      (ok (get tier cert))
      err-expired-certification
    )
    err-not-certified
  )
)

(define-read-only (get-certification-score (business principal))
  (match (map-get? certifications business)
    cert (ok (get score cert))
    err-not-certified
  )
)

(define-read-only (is-certification-expired (business principal))
  (match (map-get? certifications business)
    cert (ok (< (get expiry-height cert) stacks-block-height))
    err-not-certified
  )
)

(define-read-only (get-certifier-info (certifier principal))
  (map-get? authorized-certifiers certifier)
)

(define-read-only (get-certification-history-entry (business principal) (index uint))
  (map-get? certification-history { business: business, index: index })
)

(define-read-only (get-tier-stats (tier uint))
  (default-to 
    { total-issued: u0, currently-active: u0 }
    (map-get? tier-statistics tier)
  )
)

(define-read-only (get-total-certifications)
  (ok (var-get total-certifications-issued))
)

(define-read-only (get-active-certifications)
  (ok (var-get total-active-certifications))
)

(define-read-only (get-certification-fee)
  (ok (var-get certification-fee))
)

(define-read-only (is-contract-paused)
  (ok (var-get contract-paused))
)

(define-read-only (get-tier-name (tier uint))
  (ok
    (if (is-eq tier tier-bronze)
      "bronze"
      (if (is-eq tier tier-silver)
        "silver"
        (if (is-eq tier tier-gold)
          "gold"
          "platinum"
        )
      )
    )
  )
)

(define-read-only (calculate-tier-eligibility (score uint))
  (ok
    (if (>= score platinum-min-score)
      tier-platinum
      (if (>= score gold-min-score)
        tier-gold
        (if (>= score silver-min-score)
          tier-silver
          (if (>= score bronze-min-score)
            tier-bronze
            u0
          )
        )
      )
    )
  )
)

(define-read-only (get-contract-owner)
  (ok contract-owner)
)

(define-read-only (get-blocks-until-expiry (business principal))
  (match (map-get? certifications business)
    cert 
      (if (>= (get expiry-height cert) stacks-block-height)
        (ok (- (get expiry-height cert) stacks-block-height))
        (ok u0)
      )
    err-not-certified
  )
)

;; Initialize contract
(begin
  (map-set authorized-certifiers contract-owner
    {
      authorized: true,
      authorization-height: stacks-block-height,
      certifications-issued: u0
    }
  )
)

;; title: green-certification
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

