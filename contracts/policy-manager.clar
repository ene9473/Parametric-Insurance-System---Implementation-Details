;; Policy Management Contract
;; Handles individual farmer policies, registration, and policy lifecycle management

;; Constants
(define-constant CONTRACT-OWNER tx-sender)
(define-constant ERR-NOT-AUTHORIZED (err u300))
(define-constant ERR-POLICY-NOT-FOUND (err u301))
(define-constant ERR-FARMER-NOT-REGISTERED (err u302))
(define-constant ERR-INVALID-COVERAGE-TYPE (err u303))
(define-constant ERR-POLICY-EXPIRED (err u304))
(define-constant ERR-POLICY-ALREADY-ACTIVE (err u305))
(define-constant ERR-INSUFFICIENT-PREMIUM (err u306))
(define-constant ERR-INVALID-INPUT (err u307))
(define-constant ERR-MAX-POLICIES-REACHED (err u308))

;; Coverage type constants
(define-constant DROUGHT-PROTECTION u1)
(define-constant FLOOD-PROTECTION u2)
(define-constant TEMPERATURE-PROTECTION u3)
(define-constant MULTI-PERIL u4)

;; Data Variables
(define-data-var total-farmers uint u0)
(define-data-var total-active-policies uint u0)
(define-data-var policy-counter uint u0)
(define-data-var max-policies-per-farmer uint u5)
(define-data-var minimum-policy-duration uint u1440) ;; ~10 days in blocks

;; Data Maps
(define-map farmer-registry
  { farmer: principal }
  {
    registered: bool,
    registration-date: uint,
    farm-location: (string-ascii 50),
    farm-size: uint, ;; in hectares * 100 for precision
    primary-crop: (string-ascii 30),
    contact-info: (string-ascii 100),
    verified: bool,
    total-policies: uint,
    active-policies: uint
  }
)

(define-map policy-details
  { policy-id: uint }
  {
    farmer: principal,
    coverage-type: uint,
    region: (string-ascii 50),
    crop-type: (string-ascii 30),
    farm-size-covered: uint,
    premium-amount: uint,
    coverage-amount: uint,
    deductible: uint,
    start-date: uint,
    end-date: uint,
    status: (string-ascii 20), ;; "active", "expired", "cancelled", "claimed"
    created-at: uint,
    last-updated: uint
  }
)

(define-map coverage-types
  { coverage-id: uint }
  {
    name: (string-ascii 30),
    description: (string-ascii 100),
    base-premium-rate: uint, ;; per hectare per season * 100
    max-coverage-ratio: uint, ;; percentage * 100
    min-farm-size: uint,
    active: bool
  }
)

(define-map policy-terms
  { policy-id: uint }
  {
    rainfall-min: uint,
    rainfall-max: uint,
    temperature-min: uint,
    temperature-max: uint,
    trigger-period: uint, ;; consecutive days
    payout-percentage: uint, ;; percentage of coverage * 100
    waiting-period: uint ;; blocks before coverage starts
  }
)

(define-map farmer-policy-history
  { farmer: principal, policy-index: uint }
  {
    policy-id: uint,
    season: (string-ascii 20),
    year: uint,
    claim-made: bool,
    payout-received: uint
  }
)

;; Initialize coverage types
(map-set coverage-types
  { coverage-id: DROUGHT-PROTECTION }
  {
    name: "Drought Protection",
    description: "Coverage for insufficient rainfall during growing season",
    base-premium-rate: u500, ;; 5.00 per hectare
    max-coverage-ratio: u8000, ;; 80% of crop value
    min-farm-size: u50, ;; 0.5 hectares
    active: true
  }
)

(map-set coverage-types
  { coverage-id: FLOOD-PROTECTION }
  {
    name: "Flood Protection",
    description: "Coverage for excessive rainfall and flooding",
    base-premium-rate: u400, ;; 4.00 per hectare
    max-coverage-ratio: u7000, ;; 70% of crop value
    min-farm-size: u50,
    active: true
  }
)

(map-set coverage-types
  { coverage-id: TEMPERATURE-PROTECTION }
  {
    name: "Temperature Protection",
    description: "Coverage for extreme temperature events",
    base-premium-rate: u300, ;; 3.00 per hectare
    max-coverage-ratio: u6000, ;; 60% of crop value
    min-farm-size: u50,
    active: true
  }
)

(map-set coverage-types
  { coverage-id: MULTI-PERIL }
  {
    name: "Multi-Peril Coverage",
    description: "Comprehensive coverage for multiple weather risks",
    base-premium-rate: u1000, ;; 10.00 per hectare
    max-coverage-ratio: u9000, ;; 90% of crop value
    min-farm-size: u100, ;; 1.0 hectare minimum
    active: true
  }
)

;; Read-only functions
(define-read-only (get-farmer-info (farmer principal))
  (map-get? farmer-registry { farmer: farmer })
)

(define-read-only (get-policy-details (policy-id uint))
  (map-get? policy-details { policy-id: policy-id })
)

(define-read-only (get-policy-terms (policy-id uint))
  (map-get? policy-terms { policy-id: policy-id })
)

(define-read-only (get-coverage-type (coverage-id uint))
  (map-get? coverage-types { coverage-id: coverage-id })
)

(define-read-only (get-system-stats)
  {
    total-farmers: (var-get total-farmers),
    total-active-policies: (var-get total-active-policies),
    policy-counter: (var-get policy-counter),
    max-policies-per-farmer: (var-get max-policies-per-farmer),
    min-policy-duration: (var-get minimum-policy-duration)
  }
)

(define-read-only (is-farmer-registered (farmer principal))
  (match (map-get? farmer-registry { farmer: farmer })
    farmer-data (get registered farmer-data)
    false
  )
)

(define-read-only (is-policy-active (policy-id uint))
  (match (map-get? policy-details { policy-id: policy-id })
    policy-data
    (and
      (is-eq (get status policy-data) "active")
      (>= (get end-date policy-data) block-height)
    )
    false
  )
)

;; Administrative functions
(define-public (update-max-policies-per-farmer (new-max uint))
  (begin
    (asserts! (is-eq tx-sender CONTRACT-OWNER) ERR-NOT-AUTHORIZED)
    (asserts! (and (>= new-max u1) (<= new-max u10)) ERR-INVALID-INPUT)
    (var-set max-policies-per-farmer new-max)
    (ok new-max)
  )
)

(define-public (update-coverage-type
  (coverage-id uint)
  (base-premium-rate uint)
  (max-coverage-ratio uint)
  (active bool)
)
  (begin
    (asserts! (is-eq tx-sender CONTRACT-OWNER) ERR-NOT-AUTHORIZED)
    (asserts! (and (>= coverage-id u1) (<= coverage-id u4)) ERR-INVALID-COVERAGE-TYPE)

    (match (map-get? coverage-types { coverage-id: coverage-id })
      coverage-data
      (begin
        (map-set coverage-types
          { coverage-id: coverage-id }
          (merge coverage-data {
            base-premium-rate: base-premium-rate,
            max-coverage-ratio: max-coverage-ratio,
            active: active
          })
        )
        (ok true)
      )
      ERR-INVALID-COVERAGE-TYPE
    )
  )
)

;; Farmer registration
(define-public (register-farmer
  (farm-location (string-ascii 50))
  (farm-size uint)
  (primary-crop (string-ascii 30))
  (contact-info (string-ascii 100))
)
  (begin
    (asserts! (> farm-size u0) ERR-INVALID-INPUT)
    (asserts! (not (is-farmer-registered tx-sender)) ERR-POLICY-ALREADY-ACTIVE)

    (map-set farmer-registry
      { farmer: tx-sender }
      {
        registered: true,
        registration-date: block-height,
        farm-location: farm-location,
        farm-size: farm-size,
        primary-crop: primary-crop,
        contact-info: contact-info,
        verified: false,
        total-policies: u0,
        active-policies: u0
      }
    )

    (var-set total-farmers (+ (var-get total-farmers) u1))
    (ok true)
  )
)

(define-public (verify-farmer (farmer principal))
  (begin
    (asserts! (is-eq tx-sender CONTRACT-OWNER) ERR-NOT-AUTHORIZED)

    (match (map-get? farmer-registry { farmer: farmer })
      farmer-data
      (begin
        (asserts! (get registered farmer-data) ERR-FARMER-NOT-REGISTERED)
        (map-set farmer-registry
          { farmer: farmer }
          (merge farmer-data { verified: true })
        )
        (ok true)
      )
      ERR-FARMER-NOT-REGISTERED
    )
  )
)

;; Policy creation
(define-public (create-policy
  (coverage-type uint)
  (region (string-ascii 50))
  (crop-type (string-ascii 30))
  (farm-size-covered uint)
  (coverage-amount uint)
  (duration-blocks uint)
  (rainfall-min uint)
  (rainfall-max uint)
  (temperature-min uint)
  (temperature-max uint)
)
  (begin
    (asserts! (is-farmer-registered tx-sender) ERR-FARMER-NOT-REGISTERED)
    (asserts! (and (>= coverage-type u1) (<= coverage-type u4)) ERR-INVALID-COVERAGE-TYPE)
    (asserts! (>= duration-blocks (var-get minimum-policy-duration)) ERR-INVALID-INPUT)

    (let
      (
        (farmer-data (unwrap! (map-get? farmer-registry { farmer: tx-sender }) ERR-FARMER-NOT-REGISTERED))
        (coverage-info (unwrap! (map-get? coverage-types { coverage-id: coverage-type }) ERR-INVALID-COVERAGE-TYPE))
        (policy-id (+ (var-get policy-counter) u1))
        (premium-amount (calculate-premium coverage-type farm-size-covered duration-blocks))
        (end-date (+ block-height duration-blocks))
      )

      (asserts! (get verified farmer-data) ERR-NOT-AUTHORIZED)
      (asserts! (get active coverage-info) ERR-INVALID-COVERAGE-TYPE)
      (asserts! (< (get active-policies farmer-data) (var-get max-policies-per-farmer)) ERR-MAX-POLICIES-REACHED)
      (asserts! (>= farm-size-covered (get min-farm-size coverage-info)) ERR-INVALID-INPUT)
      (asserts! (<= coverage-amount (* farm-size-covered (get max-coverage-ratio coverage-info))) ERR-INVALID-INPUT)

      ;; Create policy record
      (map-set policy-details
        { policy-id: policy-id }
        {
          farmer: tx-sender,
          coverage-type: coverage-type,
          region: region,
          crop-type: crop-type,
          farm-size-covered: farm-size-covered,
          premium-amount: premium-amount,
          coverage-amount: coverage-amount,
          deductible: (/ coverage-amount u10), ;; 10% deductible
          start-date: block-height,
          end-date: end-date,
          status: "active",
          created-at: block-height,
          last-updated: block-height
        }
      )

      ;; Set policy terms
      (map-set policy-terms
        { policy-id: policy-id }
        {
          rainfall-min: rainfall-min,
          rainfall-max: rainfall-max,
          temperature-min: temperature-min,
          temperature-max: temperature-max,
          trigger-period: u3, ;; 3 consecutive days
          payout-percentage: u10000, ;; 100% of coverage
          waiting-period: u144 ;; ~1 day waiting period
        }
      )

      ;; Update farmer statistics
      (map-set farmer-registry
        { farmer: tx-sender }
        (merge farmer-data {
          total-policies: (+ (get total-policies farmer-data) u1),
          active-policies: (+ (get active-policies farmer-data) u1)
        })
      )

      ;; Update counters
      (var-set policy-counter policy-id)
      (var-set total-active-policies (+ (var-get total-active-policies) u1))

      (ok policy-id)
    )
  )
)

;; Premium calculation
(define-private (calculate-premium (coverage-type uint) (farm-size uint) (duration-blocks uint))
  (match (map-get? coverage-types { coverage-id: coverage-type })
    coverage-info
    (let
      (
        (base-rate (get base-premium-rate coverage-info))
        (duration-factor (/ duration-blocks u1440)) ;; Convert to ~10-day periods
        (base-premium (* (* farm-size base-rate) duration-factor))
      )
      (/ base-premium u100) ;; Adjust for precision
    )
    u0
  )
)

;; Policy management
(define-public (cancel-policy (policy-id uint))
  (begin
    (match (map-get? policy-details { policy-id: policy-id })
      policy-data
      (begin
        (asserts! (is-eq tx-sender (get farmer policy-data)) ERR-NOT-AUTHORIZED)
        (asserts! (is-eq (get status policy-data) "active") ERR-POLICY-NOT-FOUND)

        ;; Update policy status
        (map-set policy-details
          { policy-id: policy-id }
          (merge policy-data {
            status: "cancelled",
            last-updated: block-height
          })
        )

        ;; Update farmer active policy count
        (match (map-get? farmer-registry { farmer: tx-sender })
          farmer-data
          (map-set farmer-registry
            { farmer: tx-sender }
            (merge farmer-data {
              active-policies: (- (get active-policies farmer-data) u1)
            })
          )
          false
        )

        ;; Update system counter
        (var-set total-active-policies (- (var-get total-active-policies) u1))

        (ok true)
      )
      ERR-POLICY-NOT-FOUND
    )
  )
)

(define-public (renew-policy
  (policy-id uint)
  (new-duration-blocks uint)
  (new-coverage-amount uint)
)
  (begin
    (asserts! (>= new-duration-blocks (var-get minimum-policy-duration)) ERR-INVALID-INPUT)

    (match (map-get? policy-details { policy-id: policy-id })
      policy-data
      (begin
        (asserts! (is-eq tx-sender (get farmer policy-data)) ERR-NOT-AUTHORIZED)
        (asserts! (is-eq (get status policy-data) "expired") ERR-POLICY-ALREADY-ACTIVE)

        (let
          (
            (new-premium (calculate-premium
              (get coverage-type policy-data)
              (get farm-size-covered policy-data)
              new-duration-blocks
            ))
            (new-end-date (+ block-height new-duration-blocks))
          )

          ;; Update policy with renewal terms
          (map-set policy-details
            { policy-id: policy-id }
            (merge policy-data {
              premium-amount: new-premium,
              coverage-amount: new-coverage-amount,
              start-date: block-height,
              end-date: new-end-date,
              status: "active",
              last-updated: block-height
            })
          )

          ;; Update farmer active policy count
          (match (map-get? farmer-registry { farmer: tx-sender })
            farmer-data
            (map-set farmer-registry
              { farmer: tx-sender }
              (merge farmer-data {
                active-policies: (+ (get active-policies farmer-data) u1)
              })
            )
            false
          )

          ;; Update system counter
          (var-set total-active-policies (+ (var-get total-active-policies) u1))

          (ok new-premium)
        )
      )
      ERR-POLICY-NOT-FOUND
    )
  )
)

;; Policy status updates
(define-public (update-policy-status (policy-id uint) (new-status (string-ascii 20)))
  (begin
    (asserts! (is-eq tx-sender CONTRACT-OWNER) ERR-NOT-AUTHORIZED)

    (match (map-get? policy-details { policy-id: policy-id })
      policy-data
      (begin
        (map-set policy-details
          { policy-id: policy-id }
          (merge policy-data {
            status: new-status,
            last-updated: block-height
          })
        )

        ;; Update active policy count if status changed to inactive
        (if (and
              (is-eq (get status policy-data) "active")
              (not (is-eq new-status "active"))
            )
          (var-set total-active-policies (- (var-get total-active-policies) u1))
          (if (and
                (not (is-eq (get status policy-data) "active"))
                (is-eq new-status "active")
              )
            (var-set total-active-policies (+ (var-get total-active-policies) u1))
            false
          )
        )

        (ok true)
      )
      ERR-POLICY-NOT-FOUND
    )
  )
)

;; Query functions
(define-read-only (get-farmer-active-policies (farmer principal))
  (match (map-get? farmer-registry { farmer: farmer })
    farmer-data (get active-policies farmer-data)
    u0
  )
)

(define-read-only (calculate-policy-premium
  (coverage-type uint)
  (farm-size uint)
  (duration-blocks uint)
)
  (calculate-premium coverage-type farm-size duration-blocks)
)

(define-read-only (is-policy-eligible-for-renewal (policy-id uint))
  (match (map-get? policy-details { policy-id: policy-id })
    policy-data
    (and
      (is-eq (get status policy-data) "expired")
      (<= (get end-date policy-data) block-height)
    )
    false
  )
)
