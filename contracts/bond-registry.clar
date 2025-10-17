;; Bond Registry Contract
;; Manages bond issuance, ownership tracking, and payment processing for SME bonds

;; Constants
(define-constant contract-owner tx-sender)
(define-constant err-owner-only (err u100))
(define-constant err-not-found (err u101))
(define-constant err-unauthorized (err u102))
(define-constant err-invalid-amount (err u103))
(define-constant err-bond-not-active (err u104))
(define-constant err-insufficient-balance (err u105))
(define-constant err-already-exists (err u106))
(define-constant err-invalid-parameters (err u107))
(define-constant err-payment-failed (err u108))
(define-constant err-bond-mature (err u109))
(define-constant err-bond-defaulted (err u110))

;; Bond status constants
(define-constant bond-status-pending u0)
(define-constant bond-status-active u1)
(define-constant bond-status-mature u2)
(define-constant bond-status-defaulted u3)

;; Data Variables
(define-data-var next-bond-id uint u1)
(define-data-var platform-fee-rate uint u100) ;; 1% in basis points (10000 = 100%)
(define-data-var total-bonds-issued uint u0)
(define-data-var total-volume uint u0)

;; Data Maps
;; Bond registry - stores all bond information
(define-map bonds
  uint ;; bond-id
  {
    issuer: principal,
    bond-name: (string-ascii 50),
    description: (string-ascii 200),
    face-value: uint,
    coupon-rate: uint, ;; annual interest rate in basis points
    maturity-date: uint, ;; block height
    issue-date: uint, ;; block height
    total-supply: uint,
    remaining-supply: uint,
    min-investment: uint,
    status: uint,
    total-raised: uint,
    last-payment-date: uint,
    payment-frequency: uint ;; blocks between payments
  }
)

;; Bond ownership tracking
(define-map bond-balances
  { bond-id: uint, holder: principal }
  uint ;; amount owned
)

;; Bond holder registry for each bond
(define-map bond-holders
  uint ;; bond-id
  (list 1000 principal) ;; list of holders
)

;; Issuer profile and permissions
(define-map issuer-profiles
  principal
  {
    company-name: (string-ascii 100),
    registration-date: uint,
    total-bonds-issued: uint,
    total-amount-raised: uint,
    is-verified: bool,
    credit-rating: uint ;; 1-10 scale
  }
)

;; Payment schedule tracking
(define-map payment-schedules
  { bond-id: uint, payment-number: uint }
  {
    due-date: uint,
    amount: uint,
    paid: bool,
    payment-date: uint
  }
)

;; Investor profiles
(define-map investor-profiles
  principal
  {
    registration-date: uint,
    total-investments: uint,
    bonds-held: uint,
    is-accredited: bool
  }
)

;; Private Functions

;; Calculate coupon payment amount
(define-private (calculate-coupon-payment (bond-id uint) (holder-balance uint))
  (let (
    (bond-data (unwrap! (map-get? bonds bond-id) u0))
    (face-value (get face-value bond-data))
    (coupon-rate (get coupon-rate bond-data))
    (total-supply (get total-supply bond-data))
    (payment-frequency (get payment-frequency bond-data))
  )
    (/ (* (* holder-balance coupon-rate) face-value) (* total-supply (* u10000 payment-frequency)))
  )
)

;; Check if bond is active and not matured
(define-private (is-bond-active (bond-id uint))
  (let (
    (bond-data (unwrap! (map-get? bonds bond-id) false))
    (status (get status bond-data))
    (maturity-date (get maturity-date bond-data))
  )
    (and 
      (is-eq status bond-status-active)
      (< burn-block-height maturity-date)
    )
  )
)

;; Add holder to bond holders list
(define-private (add-bond-holder (bond-id uint) (holder principal))
  (let (
    (current-holders (default-to (list) (map-get? bond-holders bond-id)))
  )
    (if (is-none (index-of current-holders holder))
      (map-set bond-holders bond-id (unwrap! (as-max-len? (append current-holders holder) u1000) false))
      true
    )
  )
)

;; Public Functions

;; Register as issuer
(define-public (register-issuer (company-name (string-ascii 100)))
  (let (
    (caller tx-sender)
  )
    (asserts! (is-none (map-get? issuer-profiles caller)) err-already-exists)
    (map-set issuer-profiles caller {
      company-name: company-name,
      registration-date: burn-block-height,
      total-bonds-issued: u0,
      total-amount-raised: u0,
      is-verified: false,
      credit-rating: u5
    })
    (ok true)
  )
)

;; Register as investor
(define-public (register-investor)
  (let (
    (caller tx-sender)
  )
    (asserts! (is-none (map-get? investor-profiles caller)) err-already-exists)
    (map-set investor-profiles caller {
      registration-date: burn-block-height,
      total-investments: u0,
      bonds-held: u0,
      is-accredited: false
    })
    (ok true)
  )
)

;; Issue new bond
(define-public (issue-bond 
  (bond-name (string-ascii 50))
  (description (string-ascii 200))
  (face-value uint)
  (coupon-rate uint)
  (maturity-blocks uint)
  (total-supply uint)
  (min-investment uint)
  (payment-frequency uint)
)
  (let (
    (caller tx-sender)
    (bond-id (var-get next-bond-id))
    (maturity-date (+ burn-block-height maturity-blocks))
  )
    ;; Validate inputs
    (asserts! (> face-value u0) err-invalid-parameters)
    (asserts! (> total-supply u0) err-invalid-parameters)
    (asserts! (> maturity-blocks u0) err-invalid-parameters)
    (asserts! (<= coupon-rate u10000) err-invalid-parameters) ;; Max 100% interest
    (asserts! (> payment-frequency u0) err-invalid-parameters)
    
    ;; Check if issuer is registered
    (asserts! (is-some (map-get? issuer-profiles caller)) err-unauthorized)
    
    ;; Create bond
    (map-set bonds bond-id {
      issuer: caller,
      bond-name: bond-name,
      description: description,
      face-value: face-value,
      coupon-rate: coupon-rate,
      maturity-date: maturity-date,
      issue-date: burn-block-height,
      total-supply: total-supply,
      remaining-supply: total-supply,
      min-investment: min-investment,
      status: bond-status-active,
      total-raised: u0,
      last-payment-date: burn-block-height,
      payment-frequency: payment-frequency
    })
    
    ;; Update issuer profile
    (let (
      (issuer-profile (unwrap! (map-get? issuer-profiles caller) err-not-found))
    )
      (map-set issuer-profiles caller {
        company-name: (get company-name issuer-profile),
        registration-date: (get registration-date issuer-profile),
        total-bonds-issued: (+ (get total-bonds-issued issuer-profile) u1),
        total-amount-raised: (get total-amount-raised issuer-profile),
        is-verified: (get is-verified issuer-profile),
        credit-rating: (get credit-rating issuer-profile)
      })
    )
    
    ;; Update global counters
    (var-set next-bond-id (+ bond-id u1))
    (var-set total-bonds-issued (+ (var-get total-bonds-issued) u1))
    
    (ok bond-id)
  )
)

;; Purchase bond tokens
(define-public (purchase-bonds (bond-id uint) (amount uint))
  (let (
    (caller tx-sender)
    (bond-data (unwrap! (map-get? bonds bond-id) err-not-found))
    (remaining-supply (get remaining-supply bond-data))
    (min-investment (get min-investment bond-data))
    (face-value (get face-value bond-data))
    (cost (* amount face-value))
    (current-balance (default-to u0 (map-get? bond-balances { bond-id: bond-id, holder: caller })))
  )
    ;; Validate purchase
    (asserts! (is-bond-active bond-id) err-bond-not-active)
    (asserts! (>= amount min-investment) err-invalid-amount)
    (asserts! (<= amount remaining-supply) err-insufficient-balance)
    
    ;; Ensure investor is registered
    (asserts! (is-some (map-get? investor-profiles caller)) err-unauthorized)
    
    ;; Transfer STX from buyer (this would be implemented with actual STX transfer in real deployment)
    ;; For this demo, we'll assume the payment is successful
    
    ;; Update bond balance
    (map-set bond-balances 
      { bond-id: bond-id, holder: caller }
      (+ current-balance amount)
    )
    
    ;; Add to bond holders list
    (add-bond-holder bond-id caller)
    
    ;; Update bond data
    (map-set bonds bond-id
      (merge bond-data {
        remaining-supply: (- remaining-supply amount),
        total-raised: (+ (get total-raised bond-data) cost)
      })
    )
    
    ;; Update investor profile
    (let (
      (investor-profile (unwrap! (map-get? investor-profiles caller) err-not-found))
    )
      (map-set investor-profiles caller
        (merge investor-profile {
          total-investments: (+ (get total-investments investor-profile) cost),
          bonds-held: (+ (get bonds-held investor-profile) u1)
        })
      )
    )
    
    ;; Update global volume
    (var-set total-volume (+ (var-get total-volume) cost))
    
    (ok amount)
  )
)

;; Make coupon payment (called by issuer)
(define-public (make-coupon-payment (bond-id uint))
  (let (
    (caller tx-sender)
    (bond-data (unwrap! (map-get? bonds bond-id) err-not-found))
    (issuer (get issuer bond-data))
    (payment-frequency (get payment-frequency bond-data))
    (last-payment-date (get last-payment-date bond-data))
  )
    ;; Only issuer can make payments
    (asserts! (is-eq caller issuer) err-unauthorized)
    
    ;; Check if payment is due
    (asserts! (>= (- burn-block-height last-payment-date) payment-frequency) err-invalid-parameters)
    
    ;; Check bond is still active
    (asserts! (is-bond-active bond-id) err-bond-not-active)
    
    ;; Update last payment date
    (map-set bonds bond-id
      (merge bond-data {
        last-payment-date: burn-block-height
      })
    )
    
    ;; In a real implementation, this would distribute payments to all holders
    ;; For demo purposes, we'll just mark the payment as made
    (ok true)
  )
)

;; Mature bond (final principal payment)
(define-public (mature-bond (bond-id uint))
  (let (
    (caller tx-sender)
    (bond-data (unwrap! (map-get? bonds bond-id) err-not-found))
    (issuer (get issuer bond-data))
    (maturity-date (get maturity-date bond-data))
  )
    ;; Only issuer can mature bond
    (asserts! (is-eq caller issuer) err-unauthorized)
    
    ;; Check if bond has reached maturity
    (asserts! (>= burn-block-height maturity-date) err-invalid-parameters)
    
    ;; Update bond status
    (map-set bonds bond-id
      (merge bond-data {
        status: bond-status-mature
      })
    )
    
    ;; In real implementation, return principal to all holders
    (ok true)
  )
)

;; Read-only functions

;; Get bond details
(define-read-only (get-bond-details (bond-id uint))
  (map-get? bonds bond-id)
)

;; Get bond balance for holder
(define-read-only (get-bond-balance (bond-id uint) (holder principal))
  (default-to u0 (map-get? bond-balances { bond-id: bond-id, holder: holder }))
)

;; Get issuer profile
(define-read-only (get-issuer-profile (issuer principal))
  (map-get? issuer-profiles issuer)
)

;; Get investor profile
(define-read-only (get-investor-profile (investor principal))
  (map-get? investor-profiles investor)
)

;; Get platform statistics
(define-read-only (get-platform-stats)
  {
    total-bonds: (var-get total-bonds-issued),
    total-volume: (var-get total-volume),
    next-bond-id: (var-get next-bond-id),
    platform-fee-rate: (var-get platform-fee-rate)
  }
)

;; Get bond holders list
(define-read-only (get-bond-holders (bond-id uint))
  (map-get? bond-holders bond-id)
)
