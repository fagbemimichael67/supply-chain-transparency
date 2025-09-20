;; Product Registry Contract
;; Registry for tracking product authenticity and origin
;; Comprehensive product lifecycle management system

;; Constants
(define-constant CONTRACT_OWNER tx-sender)
(define-constant ERR_OWNER_ONLY (err u100))
(define-constant ERR_PRODUCT_EXISTS (err u101))
(define-constant ERR_PRODUCT_NOT_FOUND (err u102))
(define-constant ERR_UNAUTHORIZED (err u103))
(define-constant ERR_INVALID_STATUS (err u104))
(define-constant ERR_INVALID_DATA (err u105))
(define-constant ERR_CERTIFICATION_EXISTS (err u106))
(define-constant ERR_INVALID_STAGE (err u107))
(define-constant ERR_PAUSED (err u108))

;; Product Status Constants
(define-constant STATUS_CREATED u0)
(define-constant STATUS_IN_PRODUCTION u1)
(define-constant STATUS_QUALITY_CHECK u2)
(define-constant STATUS_READY_FOR_SHIPMENT u3)
(define-constant STATUS_IN_TRANSIT u4)
(define-constant STATUS_DELIVERED u5)
(define-constant STATUS_RECALLED u6)
(define-constant STATUS_DISPOSED u7)

;; Data Variables
(define-data-var contract-paused bool false)
(define-data-var next-product-id uint u1)
(define-data-var next-certification-id uint u1)
(define-data-var total-products-registered uint u0)
(define-data-var total-certifications-issued uint u0)

;; Data Maps
(define-map products uint {
    name: (string-ascii 64),
    manufacturer: principal,
    manufacturing-location: (string-ascii 64),
    manufacturing-date: uint,
    specifications-hash: (buff 32),
    current-status: uint,
    current-owner: principal,
    created-at: uint,
    updated-at: uint,
    is-active: bool
})

(define-map product-history uint (list 20 {
    status: uint,
    timestamp: uint,
    location: (string-ascii 64),
    updated-by: principal,
    notes: (string-ascii 128)
}))

(define-map product-certifications {product-id: uint, cert-id: uint} {
    certification-type: (string-ascii 32),
    issuing-authority: (string-ascii 64),
    certification-data: (buff 64),
    issue-date: uint,
    expiry-date: uint,
    is-valid: bool
})

(define-map authorized-manufacturers principal bool)
(define-map authorized-certifiers principal bool)
(define-map product-metadata uint {
    category: (string-ascii 32),
    batch-number: (string-ascii 32),
    serial-number: (string-ascii 32),
    weight: uint,
    dimensions: (string-ascii 32),
    materials: (string-ascii 128)
})

;; Private Functions
(define-private (is-contract-owner)
    (is-eq tx-sender CONTRACT_OWNER))

(define-private (is-authorized-manufacturer (user principal))
    (default-to false (map-get? authorized-manufacturers user)))

(define-private (is-authorized-certifier (user principal))
    (default-to false (map-get? authorized-certifiers user)))

(define-private (is-valid-status (status uint))
    (<= status STATUS_DISPOSED))

(define-private (add-history-entry (product-id uint) (status uint) (location (string-ascii 64)) (notes (string-ascii 128)))
    (let ((current-history (default-to (list) (map-get? product-history product-id)))
          (new-entry {
              status: status,
              timestamp: block-height,
              location: location,
              updated-by: tx-sender,
              notes: notes
          }))
        (map-set product-history product-id 
            (unwrap-panic (as-max-len? (append current-history new-entry) u20)))))

;; Read-Only Functions
(define-read-only (get-product-details (product-id uint))
    (map-get? products product-id))

(define-read-only (get-product-history (product-id uint))
    (map-get? product-history product-id))

(define-read-only (get-product-metadata (product-id uint))
    (map-get? product-metadata product-id))

(define-read-only (get-product-certifications (product-id uint) (cert-id uint))
    (map-get? product-certifications {product-id: product-id, cert-id: cert-id}))

(define-read-only (verify-product-authenticity (product-id uint))
    (match (map-get? products product-id)
        product (ok {
            exists: true,
            manufacturer: (get manufacturer product),
            manufacturing-date: (get manufacturing-date product),
            current-status: (get current-status product),
            is-active: (get is-active product)
        })
        (ok {exists: false, manufacturer: tx-sender, manufacturing-date: u0, current-status: u0, is-active: false})))

(define-read-only (get-current-owner (product-id uint))
    (match (map-get? products product-id)
        product (ok (get current-owner product))
        (err ERR_PRODUCT_NOT_FOUND)))

(define-read-only (is-product-active (product-id uint))
    (match (map-get? products product-id)
        product (ok (get is-active product))
        (err ERR_PRODUCT_NOT_FOUND)))

(define-read-only (get-total-products)
    (ok (var-get total-products-registered)))

(define-read-only (get-total-certifications)
    (ok (var-get total-certifications-issued)))

(define-read-only (is-paused)
    (ok (var-get contract-paused)))

;; Public Functions - Administrative
(define-public (set-contract-paused (paused bool))
    (begin
        (asserts! (is-contract-owner) ERR_OWNER_ONLY)
        (var-set contract-paused paused)
        (ok paused)))

(define-public (add-authorized-manufacturer (manufacturer principal))
    (begin
        (asserts! (is-contract-owner) ERR_OWNER_ONLY)
        (map-set authorized-manufacturers manufacturer true)
        (ok true)))

(define-public (remove-authorized-manufacturer (manufacturer principal))
    (begin
        (asserts! (is-contract-owner) ERR_OWNER_ONLY)
        (map-delete authorized-manufacturers manufacturer)
        (ok true)))

(define-public (add-authorized-certifier (certifier principal))
    (begin
        (asserts! (is-contract-owner) ERR_OWNER_ONLY)
        (map-set authorized-certifiers certifier true)
        (ok true)))

(define-public (remove-authorized-certifier (certifier principal))
    (begin
        (asserts! (is-contract-owner) ERR_OWNER_ONLY)
        (map-delete authorized-certifiers certifier)
        (ok true)))

;; Public Functions - Product Management
(define-public (register-product (name (string-ascii 64)) (manufacturing-location (string-ascii 64)) 
                                (manufacturing-date uint) (specifications-hash (buff 32)))
    (let ((product-id (var-get next-product-id)))
        (asserts! (not (var-get contract-paused)) ERR_PAUSED)
        (asserts! (or (is-contract-owner) (is-authorized-manufacturer tx-sender)) ERR_UNAUTHORIZED)
        (asserts! (> (len name) u0) ERR_INVALID_DATA)
        (asserts! (> (len manufacturing-location) u0) ERR_INVALID_DATA)
        
        ;; Create product record
        (map-set products product-id {
            name: name,
            manufacturer: tx-sender,
            manufacturing-location: manufacturing-location,
            manufacturing-date: manufacturing-date,
            specifications-hash: specifications-hash,
            current-status: STATUS_CREATED,
            current-owner: tx-sender,
            created-at: block-height,
            updated-at: block-height,
            is-active: true
        })
        
        ;; Add initial history entry
        (add-history-entry product-id STATUS_CREATED manufacturing-location "Product created")
        
        ;; Update counters
        (var-set next-product-id (+ product-id u1))
        (var-set total-products-registered (+ (var-get total-products-registered) u1))
        
        (ok product-id)))

(define-public (update-product-status (product-id uint) (new-status uint) 
                                     (location (string-ascii 64)) (notes (string-ascii 128)))
    (let ((product (unwrap! (map-get? products product-id) ERR_PRODUCT_NOT_FOUND)))
        (asserts! (not (var-get contract-paused)) ERR_PAUSED)
        (asserts! (is-valid-status new-status) ERR_INVALID_STATUS)
        (asserts! (get is-active product) ERR_INVALID_STATUS)
        (asserts! (or (is-eq tx-sender (get manufacturer product)) 
                     (is-eq tx-sender (get current-owner product))
                     (is-contract-owner)) ERR_UNAUTHORIZED)
        
        ;; Update product status
        (map-set products product-id 
            (merge product {
                current-status: new-status,
                updated-at: block-height
            }))
        
        ;; Add history entry
        (add-history-entry product-id new-status location notes)
        
        (ok true)))

(define-public (set-product-metadata (product-id uint) (category (string-ascii 32)) 
                                    (batch-number (string-ascii 32)) (serial-number (string-ascii 32))
                                    (weight uint) (dimensions (string-ascii 32)) (materials (string-ascii 128)))
    (let ((product (unwrap! (map-get? products product-id) ERR_PRODUCT_NOT_FOUND)))
        (asserts! (not (var-get contract-paused)) ERR_PAUSED)
        (asserts! (or (is-eq tx-sender (get manufacturer product)) (is-contract-owner)) ERR_UNAUTHORIZED)
        
        (map-set product-metadata product-id {
            category: category,
            batch-number: batch-number,
            serial-number: serial-number,
            weight: weight,
            dimensions: dimensions,
            materials: materials
        })
        
        (ok true)))

(define-public (deactivate-product (product-id uint) (reason (string-ascii 128)))
    (let ((product (unwrap! (map-get? products product-id) ERR_PRODUCT_NOT_FOUND)))
        (asserts! (not (var-get contract-paused)) ERR_PAUSED)
        (asserts! (or (is-eq tx-sender (get manufacturer product)) (is-contract-owner)) ERR_UNAUTHORIZED)
        (asserts! (get is-active product) ERR_INVALID_STATUS)
        
        ;; Deactivate product
        (map-set products product-id 
            (merge product {
                is-active: false,
                updated-at: block-height
            }))
        
        ;; Add history entry
        (add-history-entry product-id STATUS_RECALLED "N/A" reason)
        
        (ok true)))

;; Public Functions - Certification Management
(define-public (add-certification (product-id uint) (certification-type (string-ascii 32)) 
                                 (issuing-authority (string-ascii 64)) (certification-data (buff 64))
                                 (expiry-date uint))
    (let ((cert-id (var-get next-certification-id))
          (product (unwrap! (map-get? products product-id) ERR_PRODUCT_NOT_FOUND)))
        (asserts! (not (var-get contract-paused)) ERR_PAUSED)
        (asserts! (or (is-authorized-certifier tx-sender) (is-contract-owner)) ERR_UNAUTHORIZED)
        (asserts! (get is-active product) ERR_INVALID_STATUS)
        
        ;; Create certification record
        (map-set product-certifications {product-id: product-id, cert-id: cert-id} {
            certification-type: certification-type,
            issuing-authority: issuing-authority,
            certification-data: certification-data,
            issue-date: block-height,
            expiry-date: expiry-date,
            is-valid: true
        })
        
        ;; Update counters
        (var-set next-certification-id (+ cert-id u1))
        (var-set total-certifications-issued (+ (var-get total-certifications-issued) u1))
        
        ;; Add history entry
        (add-history-entry product-id (get current-status product) "Certification Authority" 
                          (unwrap-panic (as-max-len? (concat "Certified: " certification-type) u128)))
        
        (ok cert-id)))

(define-public (revoke-certification (product-id uint) (cert-id uint))
    (let ((cert (unwrap! (map-get? product-certifications {product-id: product-id, cert-id: cert-id}) ERR_PRODUCT_NOT_FOUND)))
        (asserts! (not (var-get contract-paused)) ERR_PAUSED)
        (asserts! (or (is-authorized-certifier tx-sender) (is-contract-owner)) ERR_UNAUTHORIZED)
        (asserts! (get is-valid cert) ERR_INVALID_STATUS)
        
        ;; Revoke certification
        (map-set product-certifications {product-id: product-id, cert-id: cert-id}
            (merge cert {is-valid: false}))
        
        ;; Add history entry
        (let ((product-data (unwrap! (map-get? products product-id) ERR_PRODUCT_NOT_FOUND)))
            (add-history-entry product-id 
                              (get current-status product-data)
                              "Certification Authority"
                              (unwrap-panic (as-max-len? (concat "Revoked: " (get certification-type cert)) u128))))
        
        (ok true)))

(define-public (transfer-ownership (product-id uint) (new-owner principal))
    (let ((product (unwrap! (map-get? products product-id) ERR_PRODUCT_NOT_FOUND)))
        (asserts! (not (var-get contract-paused)) ERR_PAUSED)
        (asserts! (is-eq tx-sender (get current-owner product)) ERR_UNAUTHORIZED)
        (asserts! (get is-active product) ERR_INVALID_STATUS)
        
        ;; Transfer ownership
        (map-set products product-id 
            (merge product {
                current-owner: new-owner,
                updated-at: block-height
            }))
        
        ;; Add history entry
        (add-history-entry product-id (get current-status product) "Ownership Transfer" "Ownership transferred")
        
        (ok true)))

;; Initialize contract
(begin
    (map-set authorized-manufacturers CONTRACT_OWNER true)
    (map-set authorized-certifiers CONTRACT_OWNER true)
    (ok true))
