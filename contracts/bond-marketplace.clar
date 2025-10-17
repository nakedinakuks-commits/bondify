;; Bond Marketplace Contract
;; Manages secondary market trading of bond tokens between investors

;; Constants
(define-constant contract-owner tx-sender)
(define-constant err-owner-only (err u200))
(define-constant err-not-found (err u201))
(define-constant err-unauthorized (err u202))
(define-constant err-invalid-amount (err u203))
(define-constant err-insufficient-balance (err u204))
(define-constant err-already-exists (err u205))
(define-constant err-invalid-price (err u206))
(define-constant err-order-expired (err u207))
(define-constant err-self-trade (err u208))
(define-constant err-order-cancelled (err u209))
(define-constant err-invalid-parameters (err u210))

;; Order types
(define-constant order-type-sell u0)
(define-constant order-type-buy u1)

;; Order status
(define-constant order-status-active u0)
(define-constant order-status-filled u1)
(define-constant order-status-cancelled u2)
(define-constant order-status-expired u3)

;; Data Variables
(define-data-var next-order-id uint u1)
(define-data-var trading-fee-rate uint u50) ;; 0.5% in basis points
(define-data-var total-trading-volume uint u0)
(define-data-var total-trades-executed uint u0)
(define-data-var marketplace-enabled bool true)

;; Data Maps
;; Order book - stores all buy/sell orders
(define-map orders
  uint ;; order-id
  {
    trader: principal,
    bond-id: uint,
    order-type: uint, ;; 0 = sell, 1 = buy
    amount: uint,
    price-per-token: uint, ;; price in micro-STX per bond token
    total-value: uint,
    filled-amount: uint,
    status: uint,
    created-at: uint, ;; block height
    expires-at: uint, ;; block height
    last-updated: uint
  }
)

;; Active orders by bond for efficient querying
(define-map bond-sell-orders
  uint ;; bond-id
  (list 100 uint) ;; list of order-ids
)

(define-map bond-buy-orders
  uint ;; bond-id
  (list 100 uint) ;; list of order-ids
)

;; User's active orders
(define-map user-orders
  principal
  (list 50 uint) ;; list of order-ids
)

;; Trade history
(define-map trades
  uint ;; trade-id
  {
    sell-order-id: uint,
    buy-order-id: uint,
    bond-id: uint,
    amount: uint,
    price-per-token: uint,
    total-value: uint,
    seller: principal,
    buyer: principal,
    executed-at: uint, ;; block height
    trading-fees: uint
  }
)

(define-data-var next-trade-id uint u1)

;; Market statistics per bond
(define-map bond-market-stats
  uint ;; bond-id
  {
    last-trade-price: uint,
    daily-volume: uint,
    total-volume: uint,
    total-trades: uint,
    highest-bid: uint,
    lowest-ask: uint,
    last-updated: uint
  }
)

;; Escrow for pending orders (holds bond tokens for sell orders)
(define-map order-escrow
  uint ;; order-id
  uint ;; escrowed amount
)

;; Private Functions

;; Add order to bond's order list
(define-private (add-order-to-bond-list (bond-id uint) (order-id uint) (order-type uint))
  (if (is-eq order-type order-type-sell)
    (let (
      (current-orders (default-to (list) (map-get? bond-sell-orders bond-id)))
    )
      (map-set bond-sell-orders bond-id 
        (unwrap! (as-max-len? (append current-orders order-id) u100) false)
      )
    )
    (let (
      (current-orders (default-to (list) (map-get? bond-buy-orders bond-id)))
    )
      (map-set bond-buy-orders bond-id 
        (unwrap! (as-max-len? (append current-orders order-id) u100) false)
      )
    )
  )
)

;; Add order to user's order list
(define-private (add-order-to-user-list (trader principal) (order-id uint))
  (let (
    (current-orders (default-to (list) (map-get? user-orders trader)))
  )
    (map-set user-orders trader 
      (unwrap! (as-max-len? (append current-orders order-id) u50) false)
    )
  )
)

;; Calculate trading fees
(define-private (calculate-trading-fees (total-value uint))
  (/ (* total-value (var-get trading-fee-rate)) u10000)
)

;; Update market statistics
(define-private (update-market-stats (bond-id uint) (price uint) (amount uint) (total-value uint))
  (let (
    (current-stats (default-to 
      {
        last-trade-price: u0,
        daily-volume: u0,
        total-volume: u0,
        total-trades: u0,
        highest-bid: u0,
        lowest-ask: u0,
        last-updated: u0
      }
      (map-get? bond-market-stats bond-id)
    ))
  )
    (map-set bond-market-stats bond-id {
      last-trade-price: price,
      daily-volume: (+ (get daily-volume current-stats) total-value),
      total-volume: (+ (get total-volume current-stats) total-value),
      total-trades: (+ (get total-trades current-stats) u1),
      highest-bid: (get highest-bid current-stats),
      lowest-ask: (get lowest-ask current-stats),
      last-updated: burn-block-height
    })
  )
)

;; Check if order is still valid (not expired)
(define-private (is-order-valid (order-id uint))
  (let (
    (order-data (unwrap! (map-get? orders order-id) false))
    (status (get status order-data))
    (expires-at (get expires-at order-data))
  )
    (and 
      (is-eq status order-status-active)
      (< burn-block-height expires-at)
    )
  )
)

;; Public Functions

;; Create sell order
(define-public (create-sell-order 
  (bond-id uint)
  (amount uint)
  (price-per-token uint)
  (expires-in-blocks uint)
)
  (let (
    (caller tx-sender)
    (order-id (var-get next-order-id))
    (total-value (* amount price-per-token))
    (expires-at (+ burn-block-height expires-in-blocks))
  )
    ;; Validate inputs
    (asserts! (> amount u0) err-invalid-amount)
    (asserts! (> price-per-token u0) err-invalid-price)
    (asserts! (> expires-in-blocks u0) err-invalid-parameters)
    (asserts! (var-get marketplace-enabled) err-unauthorized)
    
    ;; In real implementation, check bond balance via bond-registry contract
    ;; For demo, assume caller has sufficient balance
    
    ;; Create the order
    (map-set orders order-id {
      trader: caller,
      bond-id: bond-id,
      order-type: order-type-sell,
      amount: amount,
      price-per-token: price-per-token,
      total-value: total-value,
      filled-amount: u0,
      status: order-status-active,
      created-at: burn-block-height,
      expires-at: expires-at,
      last-updated: burn-block-height
    })
    
    ;; Escrow the bond tokens (in real implementation, transfer from user)
    (map-set order-escrow order-id amount)
    
    ;; Add to bond's sell orders list
    (add-order-to-bond-list bond-id order-id order-type-sell)
    
    ;; Add to user's orders list
    (add-order-to-user-list caller order-id)
    
    ;; Update order counter
    (var-set next-order-id (+ order-id u1))
    
    (ok order-id)
  )
)

;; Create buy order
(define-public (create-buy-order 
  (bond-id uint)
  (amount uint)
  (price-per-token uint)
  (expires-in-blocks uint)
)
  (let (
    (caller tx-sender)
    (order-id (var-get next-order-id))
    (total-value (* amount price-per-token))
    (expires-at (+ burn-block-height expires-in-blocks))
  )
    ;; Validate inputs
    (asserts! (> amount u0) err-invalid-amount)
    (asserts! (> price-per-token u0) err-invalid-price)
    (asserts! (> expires-in-blocks u0) err-invalid-parameters)
    (asserts! (var-get marketplace-enabled) err-unauthorized)
    
    ;; In real implementation, escrow STX from buyer
    ;; For demo, assume caller has sufficient STX
    
    ;; Create the order
    (map-set orders order-id {
      trader: caller,
      bond-id: bond-id,
      order-type: order-type-buy,
      amount: amount,
      price-per-token: price-per-token,
      total-value: total-value,
      filled-amount: u0,
      status: order-status-active,
      created-at: burn-block-height,
      expires-at: expires-at,
      last-updated: burn-block-height
    })
    
    ;; Add to bond's buy orders list
    (add-order-to-bond-list bond-id order-id order-type-buy)
    
    ;; Add to user's orders list
    (add-order-to-user-list caller order-id)
    
    ;; Update order counter
    (var-set next-order-id (+ order-id u1))
    
    (ok order-id)
  )
)

;; Execute trade between matching orders
(define-public (execute-trade (sell-order-id uint) (buy-order-id uint) (trade-amount uint))
  (let (
    (caller tx-sender)
    (sell-order (unwrap! (map-get? orders sell-order-id) err-not-found))
    (buy-order (unwrap! (map-get? orders buy-order-id) err-not-found))
    (seller (get trader sell-order))
    (buyer (get trader buy-order))
    (bond-id (get bond-id sell-order))
    (sell-price (get price-per-token sell-order))
    (buy-price (get price-per-token buy-order))
    (trade-id (var-get next-trade-id))
  )
    ;; Validate trade conditions
    (asserts! (is-order-valid sell-order-id) err-order-expired)
    (asserts! (is-order-valid buy-order-id) err-order-expired)
    (asserts! (is-eq bond-id (get bond-id buy-order)) err-invalid-parameters)
    (asserts! (<= sell-price buy-price) err-invalid-price) ;; Prices must cross
    (asserts! (not (is-eq seller buyer)) err-self-trade)
    (asserts! (> trade-amount u0) err-invalid-amount)
    
    ;; Check available amounts
    (asserts! (<= trade-amount (- (get amount sell-order) (get filled-amount sell-order))) err-insufficient-balance)
    (asserts! (<= trade-amount (- (get amount buy-order) (get filled-amount buy-order))) err-insufficient-balance)
    
    ;; Execute at the sell price (price improvement for buyer)
    (let (
      (execution-price sell-price)
      (total-value (* trade-amount execution-price))
      (trading-fees (calculate-trading-fees total-value))
    )
      ;; Create trade record
      (map-set trades trade-id {
        sell-order-id: sell-order-id,
        buy-order-id: buy-order-id,
        bond-id: bond-id,
        amount: trade-amount,
        price-per-token: execution-price,
        total-value: total-value,
        seller: seller,
        buyer: buyer,
        executed-at: burn-block-height,
        trading-fees: trading-fees
      })
      
      ;; Update sell order
      (map-set orders sell-order-id 
        (merge sell-order {
          filled-amount: (+ (get filled-amount sell-order) trade-amount),
          status: (if (is-eq (+ (get filled-amount sell-order) trade-amount) (get amount sell-order)) 
                     order-status-filled 
                     order-status-active),
          last-updated: burn-block-height
        })
      )
      
      ;; Update buy order
      (map-set orders buy-order-id 
        (merge buy-order {
          filled-amount: (+ (get filled-amount buy-order) trade-amount),
          status: (if (is-eq (+ (get filled-amount buy-order) trade-amount) (get amount buy-order)) 
                     order-status-filled 
                     order-status-active),
          last-updated: burn-block-height
        })
      )
      
      ;; Update market statistics
      (update-market-stats bond-id execution-price trade-amount total-value)
      
      ;; Update global counters
      (var-set next-trade-id (+ trade-id u1))
      (var-set total-trading-volume (+ (var-get total-trading-volume) total-value))
      (var-set total-trades-executed (+ (var-get total-trades-executed) u1))
      
      ;; In real implementation:
      ;; - Transfer bond tokens from seller to buyer
      ;; - Transfer STX from buyer to seller (minus fees)
      ;; - Transfer fees to platform
      
      (ok trade-id)
    )
  )
)

;; Cancel order
(define-public (cancel-order (order-id uint))
  (let (
    (caller tx-sender)
    (order-data (unwrap! (map-get? orders order-id) err-not-found))
    (trader (get trader order-data))
  )
    ;; Only order creator can cancel
    (asserts! (is-eq caller trader) err-unauthorized)
    
    ;; Order must be active
    (asserts! (is-eq (get status order-data) order-status-active) err-order-cancelled)
    
    ;; Update order status
    (map-set orders order-id 
      (merge order-data {
        status: order-status-cancelled,
        last-updated: burn-block-height
      })
    )
    
    ;; In real implementation, return escrowed assets to trader
    (map-delete order-escrow order-id)
    
    (ok true)
  )
)

;; Admin function to toggle marketplace
(define-public (set-marketplace-enabled (enabled bool))
  (begin
    (asserts! (is-eq tx-sender contract-owner) err-owner-only)
    (var-set marketplace-enabled enabled)
    (ok true)
  )
)

;; Admin function to update trading fee rate
(define-public (set-trading-fee-rate (new-rate uint))
  (begin
    (asserts! (is-eq tx-sender contract-owner) err-owner-only)
    (asserts! (<= new-rate u1000) err-invalid-parameters) ;; Max 10%
    (var-set trading-fee-rate new-rate)
    (ok true)
  )
)

;; Read-only functions

;; Get order details
(define-read-only (get-order-details (order-id uint))
  (map-get? orders order-id)
)

;; Get trade details
(define-read-only (get-trade-details (trade-id uint))
  (map-get? trades trade-id)
)

;; Get bond's sell orders
(define-read-only (get-bond-sell-orders (bond-id uint))
  (map-get? bond-sell-orders bond-id)
)

;; Get bond's buy orders
(define-read-only (get-bond-buy-orders (bond-id uint))
  (map-get? bond-buy-orders bond-id)
)

;; Get user's orders
(define-read-only (get-user-orders (trader principal))
  (map-get? user-orders trader)
)

;; Get bond market statistics
(define-read-only (get-bond-market-stats (bond-id uint))
  (map-get? bond-market-stats bond-id)
)

;; Get marketplace statistics
(define-read-only (get-marketplace-stats)
  {
    total-volume: (var-get total-trading-volume),
    total-trades: (var-get total-trades-executed),
    next-order-id: (var-get next-order-id),
    next-trade-id: (var-get next-trade-id),
    trading-fee-rate: (var-get trading-fee-rate),
    marketplace-enabled: (var-get marketplace-enabled)
  }
)

;; Get order book depth for a bond
(define-read-only (get-order-book-depth (bond-id uint))
  (let (
    (sell-orders (default-to (list) (map-get? bond-sell-orders bond-id)))
    (buy-orders (default-to (list) (map-get? bond-buy-orders bond-id)))
  )
    {
      sell-order-count: (len sell-orders),
      buy-order-count: (len buy-orders),
      sell-orders: sell-orders,
      buy-orders: buy-orders
    }
  )
)
