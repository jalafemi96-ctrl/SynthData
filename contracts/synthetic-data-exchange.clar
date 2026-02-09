;; Synthetic Data Exchange Smart Contract
;; A decentralized marketplace for trading privacy-safe synthetic datasets
;; Enables data providers to monetize synthetic data and consumers to access quality training datasets

;; ===========================================
;; CONSTANTS
;; ===========================================

;; Error codes
(define-constant err-not-authorized (err u401))
(define-constant err-dataset-not-found (err u404))
(define-constant err-insufficient-payment (err u402))
(define-constant err-already-purchased (err u409))
(define-constant err-invalid-price (err u400))
(define-constant err-transfer-failed (err u500))
(define-constant err-max-datasets-reached (err u429))
(define-constant err-invalid-quality-score (err u422))
(define-constant err-no-earnings (err u403))
(define-constant err-dataset-inactive (err u410))

;; Contract configuration
(define-constant contract-owner tx-sender)
(define-constant platform-fee-percent u5) ;; 5% platform fee
(define-constant min-dataset-price u100000) ;; Minimum price in microSTX (0.1 STX)
(define-constant max-datasets-per-provider u100)
(define-constant min-quality-score u1)
(define-constant max-quality-score u100)

;; ===========================================
;; DATA STRUCTURES
;; ===========================================

;; Dataset information structure
(define-map datasets
    { dataset-id: uint }
    {
        provider: principal,
        title: (string-ascii 100),
        description: (string-ascii 500),
        price: uint,
        category: (string-ascii 50),
        quality-score: uint,
        created-at: uint,
        active: bool,
        total-purchases: uint
    }
)

;; User access rights to datasets
(define-map user-access
    { dataset-id: uint, user: principal }
    {
        purchased-at: uint,
        access-granted: bool
    }
)

;; Provider earnings tracking
(define-map provider-earnings
    { provider: principal }
    {
        total-earned: uint,
        available-balance: uint,
        datasets-count: uint,
        reputation-score: uint
    }
)

;; Provider reputation and ratings
(define-map provider-ratings
    { provider: principal, rater: principal }
    {
        rating: uint,
        comment: (string-ascii 200),
        dataset-id: uint,
        created-at: uint
    }
)

;; Consumer purchase history
(define-map consumer-purchases
    { consumer: principal }
    {
        total-purchases: uint,
        total-spent: uint,
        last-purchase: uint
    }
)

;; Platform statistics
(define-data-var next-dataset-id uint u1)
(define-data-var total-datasets uint u0)
(define-data-var total-transactions uint u0)
(define-data-var platform-earnings uint u0)
(define-data-var total-volume uint u0)

;; ===========================================
;; PRIVATE FUNCTIONS
;; ===========================================

;; Calculate platform fee from payment amount
(define-private (calculate-platform-fee (amount uint))
    (/ (* amount platform-fee-percent) u100)
)

;; Calculate provider payment after platform fee
(define-private (calculate-provider-payment (amount uint))
    (- amount (calculate-platform-fee amount))
)

;; Validate quality score range
(define-private (is-valid-quality-score (score uint))
    (and (>= score min-quality-score) (<= score max-quality-score))
)

;; Check if user is the dataset provider
(define-private (is-dataset-provider (dataset-id uint) (user principal))
    (match (map-get? datasets { dataset-id: dataset-id })
        dataset (is-eq (get provider dataset) user)
        false
    )
)

;; Update provider reputation based on new rating
(define-private (update-provider-reputation (provider principal) (new-rating uint))
    (let (
        (current-reputation (default-to u50 (get reputation-score (map-get? provider-earnings { provider: provider }))))
        (updated-reputation (/ (+ current-reputation new-rating) u2))
    )
        (map-set provider-earnings
            { provider: provider }
            (merge (default-to
                { total-earned: u0, available-balance: u0, datasets-count: u0, reputation-score: u50 }
                (map-get? provider-earnings { provider: provider })
            ) { reputation-score: updated-reputation })
        )
    )
)

;; Initialize provider earnings if not exists
(define-private (init-provider-earnings (provider principal))
    (if (is-none (map-get? provider-earnings { provider: provider }))
        (map-set provider-earnings
            { provider: provider }
            { total-earned: u0, available-balance: u0, datasets-count: u0, reputation-score: u50 }
        )
        true
    )
)

;; Initialize consumer purchases if not exists
(define-private (init-consumer-purchases (consumer principal))
    (if (is-none (map-get? consumer-purchases { consumer: consumer }))
        (map-set consumer-purchases
            { consumer: consumer }
            { total-purchases: u0, total-spent: u0, last-purchase: u0 }
        )
        true
    )
)

;; ===========================================
;; READ-ONLY FUNCTIONS
;; ===========================================

;; Get dataset information by ID
(define-read-only (get-dataset (dataset-id uint))
    (map-get? datasets { dataset-id: dataset-id })
)

;; Get provider earnings information
(define-read-only (get-provider-earnings (provider principal))
    (map-get? provider-earnings { provider: provider })
)

;; Check if user has access to specific dataset
(define-read-only (has-access (dataset-id uint) (user principal))
    (match (map-get? user-access { dataset-id: dataset-id, user: user })
        access-info (get access-granted access-info)
        false
    )
)

;; Get consumer purchase history
(define-read-only (get-consumer-purchases (consumer principal))
    (map-get? consumer-purchases { consumer: consumer })
)

;; Get platform statistics
(define-read-only (get-platform-stats)
    {
        total-datasets: (var-get total-datasets),
        total-transactions: (var-get total-transactions),
        platform-earnings: (var-get platform-earnings),
        total-volume: (var-get total-volume),
        next-dataset-id: (var-get next-dataset-id)
    }
)

;; Get dataset count by provider
(define-read-only (get-provider-dataset-count (provider principal))
    (default-to u0 (get datasets-count (map-get? provider-earnings { provider: provider })))
)

;; Check if dataset is active
(define-read-only (is-dataset-active (dataset-id uint))
    (match (map-get? datasets { dataset-id: dataset-id })
        dataset (get active dataset)
        false
    )
)

;; Get provider rating from specific rater
(define-read-only (get-provider-rating (provider principal) (rater principal))
    (map-get? provider-ratings { provider: provider, rater: rater })
)

;; ===========================================
;; PUBLIC FUNCTIONS
;; ===========================================

;; List a new synthetic dataset in the marketplace
(define-public (list-dataset (title (string-ascii 100)) (description (string-ascii 500))
                            (price uint) (category (string-ascii 50)) (quality-score uint))
    (let (
        (dataset-id (var-get next-dataset-id))
        (provider tx-sender)
        (current-count (get-provider-dataset-count provider))
    )
        ;; Validation checks
        (asserts! (>= price min-dataset-price) err-invalid-price)
        (asserts! (is-valid-quality-score quality-score) err-invalid-quality-score)
        (asserts! (< current-count max-datasets-per-provider) err-max-datasets-reached)
        
        ;; Initialize provider earnings if needed
        (init-provider-earnings provider)
        
        ;; Create dataset entry
        (map-set datasets
            { dataset-id: dataset-id }
            {
                provider: provider,
                title: title,
                description: description,
                price: price,
                category: category,
                quality-score: quality-score,
                created-at: stacks-block-height,
                active: true,
                total-purchases: u0
            }
        )
        
        ;; Update provider earnings count
        (map-set provider-earnings
            { provider: provider }
            (merge (unwrap-panic (map-get? provider-earnings { provider: provider }))
                   { datasets-count: (+ current-count u1) })
        )
        
        ;; Update global counters
        (var-set next-dataset-id (+ dataset-id u1))
        (var-set total-datasets (+ (var-get total-datasets) u1))
        
        (ok dataset-id)
    )
)

;; Purchase access to a synthetic dataset
(define-public (purchase-dataset (dataset-id uint))
    (let (
        (buyer tx-sender)
        (dataset-info (unwrap! (map-get? datasets { dataset-id: dataset-id }) err-dataset-not-found))
        (dataset-price (get price dataset-info))
        (provider (get provider dataset-info))
        (platform-fee (calculate-platform-fee dataset-price))
        (provider-payment (calculate-provider-payment dataset-price))
    )
        ;; Validation checks
        (asserts! (get active dataset-info) err-dataset-inactive)
        (asserts! (not (has-access dataset-id buyer)) err-already-purchased)
        
        ;; Transfer STX payment from buyer
        (unwrap! (stx-transfer? dataset-price buyer (as-contract tx-sender)) err-transfer-failed)
        
        ;; Transfer provider payment
        (unwrap! (as-contract (stx-transfer? provider-payment tx-sender provider)) err-transfer-failed)
        
        ;; Initialize consumer purchases if needed
        (init-consumer-purchases buyer)
        
        ;; Grant access to buyer
        (map-set user-access
            { dataset-id: dataset-id, user: buyer }
            {
                purchased-at: stacks-block-height,
                access-granted: true
            }
        )
        
        ;; Update dataset purchase count
        (map-set datasets
            { dataset-id: dataset-id }
            (merge dataset-info { total-purchases: (+ (get total-purchases dataset-info) u1) })
        )
        
        ;; Update provider earnings
        (let ((current-earnings (unwrap-panic (map-get? provider-earnings { provider: provider }))))
            (map-set provider-earnings
                { provider: provider }
                (merge current-earnings
                    {
                        total-earned: (+ (get total-earned current-earnings) provider-payment),
                        available-balance: (+ (get available-balance current-earnings) provider-payment)
                    }
                )
            )
        )
        
        ;; Update consumer purchase history
        (let ((current-purchases (unwrap-panic (map-get? consumer-purchases { consumer: buyer }))))
            (map-set consumer-purchases
                { consumer: buyer }
                (merge current-purchases
                    {
                        total-purchases: (+ (get total-purchases current-purchases) u1),
                        total-spent: (+ (get total-spent current-purchases) dataset-price),
                        last-purchase: stacks-block-height
                    }
                )
            )
        )
        
        ;; Update platform statistics
        (var-set total-transactions (+ (var-get total-transactions) u1))
        (var-set platform-earnings (+ (var-get platform-earnings) platform-fee))
        (var-set total-volume (+ (var-get total-volume) dataset-price))
        
        (ok true)
    )
)

;; Allow providers to withdraw their accumulated earnings
(define-public (withdraw-earnings)
    (let (
        (provider tx-sender)
        (earnings-info (unwrap! (map-get? provider-earnings { provider: provider }) err-not-authorized))
        (available-balance (get available-balance earnings-info))
    )
        ;; Check if there are earnings to withdraw
        (asserts! (> available-balance u0) err-no-earnings)
        
        ;; Transfer earnings to provider
        (unwrap! (as-contract (stx-transfer? available-balance tx-sender provider)) err-transfer-failed)
        
        ;; Update provider earnings (reset available balance)
        (map-set provider-earnings
            { provider: provider }
            (merge earnings-info { available-balance: u0 })
        )
        
        (ok available-balance)
    )
)

;; Update the price of an owned dataset
(define-public (update-dataset-price (dataset-id uint) (new-price uint))
    (let (
        (provider tx-sender)
        (dataset-info (unwrap! (map-get? datasets { dataset-id: dataset-id }) err-dataset-not-found))
    )
        ;; Validation checks
        (asserts! (is-eq (get provider dataset-info) provider) err-not-authorized)
        (asserts! (>= new-price min-dataset-price) err-invalid-price)
        
        ;; Update dataset price
        (map-set datasets
            { dataset-id: dataset-id }
            (merge dataset-info { price: new-price })
        )
        
        (ok true)
    )
)

;; Toggle dataset active status (provider only)
(define-public (toggle-dataset-status (dataset-id uint))
    (let (
        (provider tx-sender)
        (dataset-info (unwrap! (map-get? datasets { dataset-id: dataset-id }) err-dataset-not-found))
        (current-status (get active dataset-info))
    )
        ;; Validation checks
        (asserts! (is-eq (get provider dataset-info) provider) err-not-authorized)
        
        ;; Toggle active status
        (map-set datasets
            { dataset-id: dataset-id }
            (merge dataset-info { active: (not current-status) })
        )
        
        (ok (not current-status))
    )
)

;; Rate a dataset provider (buyers only)
(define-public (rate-provider (provider principal) (rating uint) 
                             (comment (string-ascii 200)) (dataset-id uint))
    (let (
        (rater tx-sender)
    )
        ;; Validation checks
        (asserts! (and (>= rating u1) (<= rating u5)) err-invalid-quality-score)
        (asserts! (has-access dataset-id rater) err-not-authorized)
        
        ;; Store rating
        (map-set provider-ratings
            { provider: provider, rater: rater }
            {
                rating: rating,
                comment: comment,
                dataset-id: dataset-id,
                created-at: stacks-block-height
            }
        )
        
        ;; Update provider reputation
        (update-provider-reputation provider rating)
        
        (ok true)
    )
)

;; Platform admin function to withdraw platform fees (contract owner only)
(define-public (withdraw-platform-fees)
    (let (
        (platform-balance (var-get platform-earnings))
    )
        ;; Only contract owner can withdraw platform fees
        (asserts! (is-eq tx-sender contract-owner) err-not-authorized)
        (asserts! (> platform-balance u0) err-no-earnings)
        
        ;; Transfer platform fees to contract owner
        (unwrap! (as-contract (stx-transfer? platform-balance tx-sender contract-owner)) err-transfer-failed)
        
        ;; Reset platform earnings
        (var-set platform-earnings u0)
        
        (ok platform-balance)
    )
)
