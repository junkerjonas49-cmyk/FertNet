;; title: fertilizer-marketplace
;; version: 1.0.0
;; summary: A blockchain-based fertilizer marketplace with authenticity verification
;; description: FertNet enables secure trading of agricultural fertilizers with built-in authenticity verification,
;;              supplier reputation tracking, and transparent marketplace operations.

;; ===== CONSTANTS =====

;; Error constants
(define-constant ERR-NOT-FOUND (err u404))
(define-constant ERR-UNAUTHORIZED (err u401))
(define-constant ERR-INSUFFICIENT-FUNDS (err u402))
(define-constant ERR-INVALID-INPUT (err u400))
(define-constant ERR-ALREADY-EXISTS (err u409))
(define-constant ERR-OUT-OF-STOCK (err u410))
(define-constant ERR-INVALID-RATING (err u411))
(define-constant ERR-TRANSACTION-FAILED (err u500))

;; Business constants
(define-constant MIN-RATING u1)
(define-constant MAX-RATING u5)
(define-constant PLATFORM-FEE u25) ;; 0.25% in basis points
(define-constant MIN-REPUTATION u0)
(define-constant MAX-REPUTATION u100)
(define-constant ESCROW-TIMEOUT u144) ;; ~24 hours in blocks

;; Contract owner
(define-constant CONTRACT-OWNER tx-sender)

;; ===== DATA VARIABLES =====

;; Global counters
(define-data-var next-product-id uint u1)
(define-data-var next-transaction-id uint u1)
(define-data-var total-products uint u0)
(define-data-var total-transactions uint u0)
(define-data-var platform-balance uint u0)

;; ===== DATA MAPS =====

;; Product information
(define-map products
  { product-id: uint }
  {
    supplier: principal,
    name: (string-ascii 100),
    category: (string-ascii 50),
    description: (string-ascii 500),
    price-per-unit: uint,
    unit-type: (string-ascii 20),
    inventory: uint,
    quality-rating: uint,
    total-ratings: uint,
    certification-hash: (buff 32),
    manufacturing-date: uint,
    expiry-date: uint,
    is-active: bool,
    created-at: uint
  }
)

;; User profiles (suppliers and buyers)
(define-map users
  { user: principal }
  {
    user-type: (string-ascii 20), ;; "supplier" or "buyer" or "both"
    reputation-score: uint,
    total-transactions: uint,
    successful-transactions: uint,
    total-products-sold: uint,
    total-amount-traded: uint,
    joined-at: uint,
    is-verified: bool
  }
)

;; Active marketplace listings
(define-map marketplace-listings
  { product-id: uint }
  {
    supplier: principal,
    quantity-available: uint,
    discount-percentage: uint,
    min-order-quantity: uint,
    max-order-quantity: uint,
    delivery-time-days: uint,
    is-negotiable: bool,
    listed-at: uint
  }
)

;; Transaction records
(define-map transactions
  { transaction-id: uint }
  {
    buyer: principal,
    seller: principal,
    product-id: uint,
    quantity: uint,
    total-price: uint,
    platform-fee: uint,
    status: (string-ascii 20), ;; "pending", "completed", "cancelled", "disputed"
    escrow-amount: uint,
    created-at: uint,
    completed-at: (optional uint)
  }
)

;; Product ratings and reviews
(define-map product-ratings
  { product-id: uint, rater: principal }
  {
    rating: uint,
    review: (string-ascii 500),
    transaction-id: uint,
    created-at: uint
  }
)

;; Supplier certifications
(define-map supplier-certifications
  { supplier: principal }
  {
    certification-type: (string-ascii 50),
    certification-number: (string-ascii 100),
    issuer: (string-ascii 100),
    issue-date: uint,
    expiry-date: uint,
    verification-hash: (buff 32),
    is-verified: bool
  }
)

;; Escrow holdings
(define-map escrow
  { transaction-id: uint }
  {
    amount: uint,
    depositor: principal,
    beneficiary: principal,
    release-height: uint,
    is-released: bool
  }
)

;; ===== PUBLIC FUNCTIONS =====

;; Register a new user (supplier or buyer)
(define-public (register-user (user-type (string-ascii 20)))
  (let ((existing-user (map-get? users { user: tx-sender })))
    (if (is-some existing-user)
      ERR-ALREADY-EXISTS
      (begin
        (map-set users
          { user: tx-sender }
          {
            user-type: user-type,
            reputation-score: u50, ;; Start with neutral reputation
            total-transactions: u0,
            successful-transactions: u0,
            total-products-sold: u0,
            total-amount-traded: u0,
            joined-at: stacks-block-height,
            is-verified: false
          }
        )
        (ok tx-sender)
      )
    )
  )
)

;; Register a new fertilizer product
(define-public (register-product
  (name (string-ascii 100))
  (category (string-ascii 50))
  (description (string-ascii 500))
  (price-per-unit uint)
  (unit-type (string-ascii 20))
  (inventory uint)
  (certification-hash (buff 32))
  (manufacturing-date uint)
  (expiry-date uint)
)
  (let (
    (product-id (var-get next-product-id))
    (user (map-get? users { user: tx-sender }))
  )
    (if (is-none user)
      ERR-UNAUTHORIZED
      (if (or (is-eq price-per-unit u0) (is-eq inventory u0) (>= manufacturing-date expiry-date))
        ERR-INVALID-INPUT
        (begin
          (map-set products
            { product-id: product-id }
            {
              supplier: tx-sender,
              name: name,
              category: category,
              description: description,
              price-per-unit: price-per-unit,
              unit-type: unit-type,
              inventory: inventory,
              quality-rating: u0,
              total-ratings: u0,
              certification-hash: certification-hash,
              manufacturing-date: manufacturing-date,
              expiry-date: expiry-date,
              is-active: true,
              created-at: stacks-block-height
            }
          )
          (var-set next-product-id (+ product-id u1))
          (var-set total-products (+ (var-get total-products) u1))
          (ok product-id)
        )
      )
    )
  )
)

;; List product in marketplace
(define-public (list-product
  (product-id uint)
  (quantity-available uint)
  (discount-percentage uint)
  (min-order-quantity uint)
  (max-order-quantity uint)
  (delivery-time-days uint)
  (is-negotiable bool)
)
  (let ((product (map-get? products { product-id: product-id })))
    (if (is-none product)
      ERR-NOT-FOUND
      (let ((product-data (unwrap-panic product)))
        (if (not (is-eq (get supplier product-data) tx-sender))
          ERR-UNAUTHORIZED
          (if (or (> quantity-available (get inventory product-data)) (> discount-percentage u100))
            ERR-INVALID-INPUT
            (begin
              (map-set marketplace-listings
                { product-id: product-id }
                {
                  supplier: tx-sender,
                  quantity-available: quantity-available,
                  discount-percentage: discount-percentage,
                  min-order-quantity: min-order-quantity,
                  max-order-quantity: max-order-quantity,
                  delivery-time-days: delivery-time-days,
                  is-negotiable: is-negotiable,
                  listed-at: stacks-block-height
                }
              )
              (ok true)
            )
          )
        )
      )
    )
  )
)

;; Purchase fertilizer product
(define-public (purchase-product (product-id uint) (quantity uint))
  (let (
    (product (map-get? products { product-id: product-id }))
    (listing (map-get? marketplace-listings { product-id: product-id }))
    (transaction-id (var-get next-transaction-id))
  )
    (if (or (is-none product) (is-none listing))
      ERR-NOT-FOUND
      (let (
        (product-data (unwrap-panic product))
        (listing-data (unwrap-panic listing))
        (total-price (* (get price-per-unit product-data) quantity))
        (discount-amount (/ (* total-price (get discount-percentage listing-data)) u100))
        (final-price (- total-price discount-amount))
        (platform-fee-amount (/ (* final-price PLATFORM-FEE) u10000))
        (seller-amount (- final-price platform-fee-amount))
      )
        (if (or 
          (> quantity (get quantity-available listing-data))
          (< quantity (get min-order-quantity listing-data))
          (> quantity (get max-order-quantity listing-data))
        )
          ERR-INVALID-INPUT
          (if (< (stx-get-balance tx-sender) final-price)
            ERR-INSUFFICIENT-FUNDS
            (match (stx-transfer? final-price tx-sender (as-contract tx-sender))
              success (begin
                ;; Create transaction record
                (map-set transactions
                  { transaction-id: transaction-id }
                  {
                    buyer: tx-sender,
                    seller: (get supplier product-data),
                    product-id: product-id,
                    quantity: quantity,
                    total-price: final-price,
                    platform-fee: platform-fee-amount,
                    status: "pending",
                    escrow-amount: seller-amount,
                    created-at: stacks-block-height,
                    completed-at: none
                  }
                )
                ;; Set up escrow
                (map-set escrow
                  { transaction-id: transaction-id }
                  {
                    amount: seller-amount,
                    depositor: tx-sender,
                    beneficiary: (get supplier product-data),
                    release-height: (+ stacks-block-height ESCROW-TIMEOUT),
                    is-released: false
                  }
                )
                ;; Update inventory
                (map-set products
                  { product-id: product-id }
                  (merge product-data { inventory: (- (get inventory product-data) quantity) })
                )
                ;; Update listing
                (map-set marketplace-listings
                  { product-id: product-id }
                  (merge listing-data { quantity-available: (- (get quantity-available listing-data) quantity) })
                )
                ;; Update counters
                (var-set next-transaction-id (+ transaction-id u1))
                (var-set total-transactions (+ (var-get total-transactions) u1))
                (var-set platform-balance (+ (var-get platform-balance) platform-fee-amount))
                (ok transaction-id)
              )
              error ERR-TRANSACTION-FAILED
            )
          )
        )
      )
    )
  )
)

;; Complete transaction and release escrow
(define-public (complete-transaction (transaction-id uint))
  (let (
    (transaction (map-get? transactions { transaction-id: transaction-id }))
    (escrow-data (map-get? escrow { transaction-id: transaction-id }))
  )
    (if (or (is-none transaction) (is-none escrow-data))
      ERR-NOT-FOUND
      (let (
        (transaction-data (unwrap-panic transaction))
        (escrow-info (unwrap-panic escrow-data))
      )
        (if (not (is-eq (get buyer transaction-data) tx-sender))
          ERR-UNAUTHORIZED
          (if (get is-released escrow-info)
            ERR-INVALID-INPUT
            (match (as-contract (stx-transfer? (get amount escrow-info) tx-sender (get beneficiary escrow-info)))
              success (begin
                ;; Mark transaction as completed
                (map-set transactions
                  { transaction-id: transaction-id }
                  (merge transaction-data { 
                    status: "completed",
                    completed-at: (some stacks-block-height)
                  })
                )
                ;; Mark escrow as released
                (map-set escrow
                  { transaction-id: transaction-id }
                  (merge escrow-info { is-released: true })
                )
                ;; Update user stats
                (update-user-stats (get buyer transaction-data) (get seller transaction-data) (get total-price transaction-data))
                (ok true)
              )
              error ERR-TRANSACTION-FAILED
            )
          )
        )
      )
    )
  )
)

;; Rate a product after purchase
(define-public (rate-product (product-id uint) (transaction-id uint) (rating uint) (review (string-ascii 500)))
  (let (
    (transaction (map-get? transactions { transaction-id: transaction-id }))
    (product (map-get? products { product-id: product-id }))
    (existing-rating (map-get? product-ratings { product-id: product-id, rater: tx-sender }))
  )
    (if (or (is-none transaction) (is-none product))
      ERR-NOT-FOUND
      (let (
        (transaction-data (unwrap-panic transaction))
        (product-data (unwrap-panic product))
      )
        (if (or 
          (not (is-eq (get buyer transaction-data) tx-sender))
          (not (is-eq (get product-id transaction-data) product-id))
          (not (is-eq (get status transaction-data) "completed"))
        )
          ERR-UNAUTHORIZED
          (if (or (< rating MIN-RATING) (> rating MAX-RATING))
            ERR-INVALID-RATING
            (if (is-some existing-rating)
              ERR-ALREADY-EXISTS
              (begin
                ;; Add rating
                (map-set product-ratings
                  { product-id: product-id, rater: tx-sender }
                  {
                    rating: rating,
                    review: review,
                    transaction-id: transaction-id,
                    created-at: stacks-block-height
                  }
                )
                ;; Update product rating
                (let (
                  (current-total-ratings (get total-ratings product-data))
                  (current-quality-rating (get quality-rating product-data))
                  (new-total-ratings (+ current-total-ratings u1))
                  (new-quality-rating (/ (+ (* current-quality-rating current-total-ratings) rating) new-total-ratings))
                )
                  (map-set products
                    { product-id: product-id }
                    (merge product-data {
                      quality-rating: new-quality-rating,
                      total-ratings: new-total-ratings
                    })
                  )
                )
                (ok true)
              )
            )
          )
        )
      )
    )
  )
)

;; Update product inventory
(define-public (update-inventory (product-id uint) (new-inventory uint))
  (let ((product (map-get? products { product-id: product-id })))
    (if (is-none product)
      ERR-NOT-FOUND
      (let ((product-data (unwrap-panic product)))
        (if (not (is-eq (get supplier product-data) tx-sender))
          ERR-UNAUTHORIZED
          (begin
            (map-set products
              { product-id: product-id }
              (merge product-data { inventory: new-inventory })
            )
            (ok true)
          )
        )
      )
    )
  )
)

;; ===== READ-ONLY FUNCTIONS =====

;; Get product details
(define-read-only (get-product (product-id uint))
  (map-get? products { product-id: product-id })
)

;; Get marketplace listing
(define-read-only (get-listing (product-id uint))
  (map-get? marketplace-listings { product-id: product-id })
)

;; Get user profile
(define-read-only (get-user (user principal))
  (map-get? users { user: user })
)

;; Get transaction details
(define-read-only (get-transaction (transaction-id uint))
  (map-get? transactions { transaction-id: transaction-id })
)

;; Get product rating by user
(define-read-only (get-product-rating (product-id uint) (rater principal))
  (map-get? product-ratings { product-id: product-id, rater: rater })
)

;; Verify product authenticity
(define-read-only (verify-authenticity (product-id uint) (provided-hash (buff 32)))
  (match (map-get? products { product-id: product-id })
    product (is-eq (get certification-hash product) provided-hash)
    false
  )
)

;; Get platform statistics
(define-read-only (get-platform-stats)
  {
    total-products: (var-get total-products),
    total-transactions: (var-get total-transactions),
    platform-balance: (var-get platform-balance)
  }
)

;; ===== PRIVATE FUNCTIONS =====

;; Update user statistics after successful transaction
(define-private (update-user-stats (buyer principal) (seller principal) (transaction-amount uint))
  (begin
    ;; Update buyer stats
    (match (map-get? users { user: buyer })
      buyer-data (map-set users
        { user: buyer }
        (merge buyer-data {
          total-transactions: (+ (get total-transactions buyer-data) u1),
          successful-transactions: (+ (get successful-transactions buyer-data) u1),
          total-amount-traded: (+ (get total-amount-traded buyer-data) transaction-amount),
          reputation-score: (if (< (+ (get reputation-score buyer-data) u1) MAX-REPUTATION) (+ (get reputation-score buyer-data) u1) MAX-REPUTATION)
        })
      )
      false
    )
    ;; Update seller stats
    (match (map-get? users { user: seller })
      seller-data (map-set users
        { user: seller }
        (merge seller-data {
          total-transactions: (+ (get total-transactions seller-data) u1),
          successful-transactions: (+ (get successful-transactions seller-data) u1),
          total-products-sold: (+ (get total-products-sold seller-data) u1),
          total-amount-traded: (+ (get total-amount-traded seller-data) transaction-amount),
          reputation-score: (if (< (+ (get reputation-score seller-data) u2) MAX-REPUTATION) (+ (get reputation-score seller-data) u2) MAX-REPUTATION)
        })
      )
      false
    )
  )
)
