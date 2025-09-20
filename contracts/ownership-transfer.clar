;; Ownership Transfer Contract
;; Smart contract for secure ownership transfers in supply chain
;; Multi-party verification and approval system

;; Constants
(define-constant CONTRACT_OWNER tx-sender)
(define-constant ERR_OWNER_ONLY (err u200))
(define-constant ERR_TRANSFER_NOT_FOUND (err u201))
(define-constant ERR_UNAUTHORIZED (err u202))
(define-constant ERR_INVALID_STATUS (err u203))
(define-constant ERR_ALREADY_APPROVED (err u204))
(define-constant ERR_INSUFFICIENT_APPROVALS (err u205))
(define-constant ERR_TRANSFER_EXPIRED (err u206))
(define-constant ERR_INVALID_PARTICIPANT (err u207))
(define-constant ERR_PAUSED (err u208))
(define-constant ERR_INVALID_CONDITIONS (err u209))

;; Transfer Status Constants
(define-constant STATUS_PENDING u0)
(define-constant STATUS_APPROVED u1)
(define-constant STATUS_COMPLETED u2)
(define-constant STATUS_CANCELLED u3)
(define-constant STATUS_EXPIRED u4)

;; Data Variables
(define-data-var contract-paused bool false)
(define-data-var next-transfer-id uint u1)
(define-data-var total-transfers uint u0)
(define-data-var total-completed-transfers uint u0)
(define-data-var required-approvals uint u2) ;; Default 2 approvals required

;; Data Maps
(define-map transfers uint {
    product-id: uint,
    from-owner: principal,
    to-owner: principal,
    initiator: principal,
    status: uint,
    created-at: uint,
    expires-at: uint,
    completed-at: (optional uint),
    transfer-conditions: (string-ascii 256),
    approval-count: uint,
    required-documents: (list 5 (string-ascii 64)),
    transfer-fee: uint
})

(define-map transfer-approvals {transfer-id: uint, approver: principal} {
    approved: bool,
    approval-date: uint,
    approval-notes: (string-ascii 128),
    conditions-met: bool
})

(define-map authorized-approvers principal bool)
(define-map participant-roles principal (string-ascii 32))

(define-map transfer-documents {transfer-id: uint, doc-id: uint} {
    document-type: (string-ascii 32),
    document-hash: (buff 32),
    uploaded-by: principal,
    upload-date: uint,
    verified: bool
})

(define-map escrow-deposits {transfer-id: uint} {
    depositor: principal,
    amount: uint,
    released: bool,
    release-date: (optional uint)
})

(define-map transfer-history uint (list 10 {
    action: (string-ascii 32),
    actor: principal,
    timestamp: uint,
    notes: (string-ascii 128)
}))

;; Private Functions
(define-private (is-contract-owner)
    (is-eq tx-sender CONTRACT_OWNER))

(define-private (is-authorized-approver (user principal))
    (default-to false (map-get? authorized-approvers user)))

(define-private (is-valid-transfer-status (status uint))
    (<= status STATUS_EXPIRED))

(define-private (add-transfer-history (transfer-id uint) (action (string-ascii 32)) (notes (string-ascii 128)))
    (let ((current-history (default-to (list) (map-get? transfer-history transfer-id)))
          (new-entry {
              action: action,
              actor: tx-sender,
              timestamp: block-height,
              notes: notes
          }))
        (map-set transfer-history transfer-id 
            (unwrap-panic (as-max-len? (append current-history new-entry) u10)))))

(define-private (check-transfer-conditions (transfer-id uint))
    (match (map-get? transfers transfer-id)
        transfer (and (>= (get approval-count transfer) (var-get required-approvals))
                     (< block-height (get expires-at transfer))
                     (is-eq (get status transfer) STATUS_APPROVED))
        false))

;; Read-Only Functions
(define-read-only (get-transfer-details (transfer-id uint))
    (map-get? transfers transfer-id))

(define-read-only (get-transfer-approvals (transfer-id uint) (approver principal))
    (map-get? transfer-approvals {transfer-id: transfer-id, approver: approver}))

(define-read-only (get-transfer-history (transfer-id uint))
    (map-get? transfer-history transfer-id))

(define-read-only (get-transfer-documents (transfer-id uint) (doc-id uint))
    (map-get? transfer-documents {transfer-id: transfer-id, doc-id: doc-id}))

(define-read-only (get-escrow-deposit (transfer-id uint))
    (map-get? escrow-deposits {transfer-id: transfer-id}))

(define-read-only (is-transfer-ready (transfer-id uint))
    (ok (check-transfer-conditions transfer-id)))

(define-read-only (get-required-approvals)
    (ok (var-get required-approvals)))

(define-read-only (get-total-transfers)
    (ok (var-get total-transfers)))

(define-read-only (get-total-completed-transfers)
    (ok (var-get total-completed-transfers)))

(define-read-only (is-paused)
    (ok (var-get contract-paused)))

(define-read-only (get-participant-role (participant principal))
    (map-get? participant-roles participant))

;; Public Functions - Administrative
(define-public (set-contract-paused (paused bool))
    (begin
        (asserts! (is-contract-owner) ERR_OWNER_ONLY)
        (var-set contract-paused paused)
        (ok paused)))

(define-public (set-required-approvals (approvals uint))
    (begin
        (asserts! (is-contract-owner) ERR_OWNER_ONLY)
        (asserts! (and (>= approvals u1) (<= approvals u5)) ERR_INVALID_CONDITIONS)
        (var-set required-approvals approvals)
        (ok approvals)))

(define-public (add-authorized-approver (approver principal))
    (begin
        (asserts! (is-contract-owner) ERR_OWNER_ONLY)
        (map-set authorized-approvers approver true)
        (ok true)))

(define-public (remove-authorized-approver (approver principal))
    (begin
        (asserts! (is-contract-owner) ERR_OWNER_ONLY)
        (map-delete authorized-approvers approver)
        (ok true)))

(define-public (set-participant-role (participant principal) (role (string-ascii 32)))
    (begin
        (asserts! (is-contract-owner) ERR_OWNER_ONLY)
        (map-set participant-roles participant role)
        (ok true)))

;; Public Functions - Transfer Management
(define-public (initiate-transfer (product-id uint) (from-owner principal) (to-owner principal)
                                 (transfer-conditions (string-ascii 256)) (expiry-blocks uint)
                                 (required-docs (list 5 (string-ascii 64))) (transfer-fee uint))
    (let ((transfer-id (var-get next-transfer-id))
          (expires-at (+ block-height expiry-blocks)))
        (asserts! (not (var-get contract-paused)) ERR_PAUSED)
        (asserts! (or (is-eq tx-sender from-owner) (is-contract-owner)) ERR_UNAUTHORIZED)
        (asserts! (not (is-eq from-owner to-owner)) ERR_INVALID_PARTICIPANT)
        (asserts! (> expiry-blocks u0) ERR_INVALID_CONDITIONS)
        
        ;; Create transfer record
        (map-set transfers transfer-id {
            product-id: product-id,
            from-owner: from-owner,
            to-owner: to-owner,
            initiator: tx-sender,
            status: STATUS_PENDING,
            created-at: block-height,
            expires-at: expires-at,
            completed-at: none,
            transfer-conditions: transfer-conditions,
            approval-count: u0,
            required-documents: required-docs,
            transfer-fee: transfer-fee
        })
        
        ;; Add to history
        (add-transfer-history transfer-id "INITIATED" "Transfer initiated")
        
        ;; Update counters
        (var-set next-transfer-id (+ transfer-id u1))
        (var-set total-transfers (+ (var-get total-transfers) u1))
        
        (ok transfer-id)))

(define-public (approve-transfer (transfer-id uint) (conditions-met bool) (approval-notes (string-ascii 128)))
    (let ((transfer (unwrap! (map-get? transfers transfer-id) ERR_TRANSFER_NOT_FOUND)))
        (asserts! (not (var-get contract-paused)) ERR_PAUSED)
        (asserts! (or (is-authorized-approver tx-sender) (is-contract-owner)) ERR_UNAUTHORIZED)
        (asserts! (is-eq (get status transfer) STATUS_PENDING) ERR_INVALID_STATUS)
        (asserts! (< block-height (get expires-at transfer)) ERR_TRANSFER_EXPIRED)
        (asserts! (is-none (map-get? transfer-approvals {transfer-id: transfer-id, approver: tx-sender})) ERR_ALREADY_APPROVED)
        
        ;; Record approval
        (map-set transfer-approvals {transfer-id: transfer-id, approver: tx-sender} {
            approved: true,
            approval-date: block-height,
            approval-notes: approval-notes,
            conditions-met: conditions-met
        })
        
        ;; Update approval count
        (let ((new-approval-count (+ (get approval-count transfer) u1)))
            (map-set transfers transfer-id 
                (merge transfer {
                    approval-count: new-approval-count,
                    status: (if (>= new-approval-count (var-get required-approvals)) STATUS_APPROVED STATUS_PENDING)
                }))
            
            ;; Add to history
            (add-transfer-history transfer-id "APPROVED" approval-notes)
            
            (ok new-approval-count))))

(define-public (reject-transfer (transfer-id uint) (rejection-reason (string-ascii 128)))
    (let ((transfer (unwrap! (map-get? transfers transfer-id) ERR_TRANSFER_NOT_FOUND)))
        (asserts! (not (var-get contract-paused)) ERR_PAUSED)
        (asserts! (or (is-authorized-approver tx-sender) (is-contract-owner)) ERR_UNAUTHORIZED)
        (asserts! (is-eq (get status transfer) STATUS_PENDING) ERR_INVALID_STATUS)
        
        ;; Cancel transfer
        (map-set transfers transfer-id 
            (merge transfer {status: STATUS_CANCELLED}))
        
        ;; Add to history
        (add-transfer-history transfer-id "REJECTED" rejection-reason)
        
        (ok true)))

(define-public (complete-transfer (transfer-id uint))
    (let ((transfer (unwrap! (map-get? transfers transfer-id) ERR_TRANSFER_NOT_FOUND)))
        (asserts! (not (var-get contract-paused)) ERR_PAUSED)
        (asserts! (or (is-eq tx-sender (get to-owner transfer)) 
                     (is-eq tx-sender (get from-owner transfer))
                     (is-contract-owner)) ERR_UNAUTHORIZED)
        (asserts! (check-transfer-conditions transfer-id) ERR_INSUFFICIENT_APPROVALS)
        
        ;; Complete transfer
        (map-set transfers transfer-id 
            (merge transfer {
                status: STATUS_COMPLETED,
                completed-at: (some block-height)
            }))
        
        ;; Add to history
        (add-transfer-history transfer-id "COMPLETED" "Transfer completed successfully")
        
        ;; Update statistics
        (var-set total-completed-transfers (+ (var-get total-completed-transfers) u1))
        
        (ok true)))

(define-public (cancel-transfer (transfer-id uint) (cancellation-reason (string-ascii 128)))
    (let ((transfer (unwrap! (map-get? transfers transfer-id) ERR_TRANSFER_NOT_FOUND)))
        (asserts! (not (var-get contract-paused)) ERR_PAUSED)
        (asserts! (or (is-eq tx-sender (get initiator transfer)) (is-contract-owner)) ERR_UNAUTHORIZED)
        (asserts! (not (is-eq (get status transfer) STATUS_COMPLETED)) ERR_INVALID_STATUS)
        
        ;; Cancel transfer
        (map-set transfers transfer-id 
            (merge transfer {status: STATUS_CANCELLED}))
        
        ;; Add to history
        (add-transfer-history transfer-id "CANCELLED" cancellation-reason)
        
        (ok true)))

;; Public Functions - Document Management
(define-public (upload-document (transfer-id uint) (doc-id uint) (document-type (string-ascii 32)) (document-hash (buff 32)))
    (let ((transfer (unwrap! (map-get? transfers transfer-id) ERR_TRANSFER_NOT_FOUND)))
        (asserts! (not (var-get contract-paused)) ERR_PAUSED)
        (asserts! (or (is-eq tx-sender (get from-owner transfer))
                     (is-eq tx-sender (get to-owner transfer))
                     (is-authorized-approver tx-sender)
                     (is-contract-owner)) ERR_UNAUTHORIZED)
        (asserts! (not (is-eq (get status transfer) STATUS_COMPLETED)) ERR_INVALID_STATUS)
        
        ;; Store document
        (map-set transfer-documents {transfer-id: transfer-id, doc-id: doc-id} {
            document-type: document-type,
            document-hash: document-hash,
            uploaded-by: tx-sender,
            upload-date: block-height,
            verified: false
        })
        
        ;; Add to history
        (add-transfer-history transfer-id "DOC_UPLOADED" 
                             (unwrap-panic (as-max-len? (concat "Document uploaded: " document-type) u128)))
        
        (ok true)))

(define-public (verify-document (transfer-id uint) (doc-id uint) (verification-notes (string-ascii 128)))
    (let ((document (unwrap! (map-get? transfer-documents {transfer-id: transfer-id, doc-id: doc-id}) ERR_TRANSFER_NOT_FOUND)))
        (asserts! (not (var-get contract-paused)) ERR_PAUSED)
        (asserts! (or (is-authorized-approver tx-sender) (is-contract-owner)) ERR_UNAUTHORIZED)
        
        ;; Verify document
        (map-set transfer-documents {transfer-id: transfer-id, doc-id: doc-id}
            (merge document {verified: true}))
        
        ;; Add to history
        (add-transfer-history transfer-id "DOC_VERIFIED" verification-notes)
        
        (ok true)))

;; Public Functions - Escrow Management
(define-public (deposit-escrow (transfer-id uint))
    (let ((transfer (unwrap! (map-get? transfers transfer-id) ERR_TRANSFER_NOT_FOUND)))
        (asserts! (not (var-get contract-paused)) ERR_PAUSED)
        (asserts! (> (get transfer-fee transfer) u0) ERR_INVALID_CONDITIONS)
        (asserts! (is-none (map-get? escrow-deposits {transfer-id: transfer-id})) ERR_ALREADY_APPROVED)
        
        ;; Transfer escrow amount
        (try! (stx-transfer? (get transfer-fee transfer) tx-sender CONTRACT_OWNER))
        
        ;; Record escrow deposit
        (map-set escrow-deposits {transfer-id: transfer-id} {
            depositor: tx-sender,
            amount: (get transfer-fee transfer),
            released: false,
            release-date: none
        })
        
        ;; Add to history
        (add-transfer-history transfer-id "ESCROW_DEPOSITED" "Escrow funds deposited")
        
        (ok true)))

(define-public (release-escrow (transfer-id uint) (recipient principal))
    (let ((transfer (unwrap! (map-get? transfers transfer-id) ERR_TRANSFER_NOT_FOUND))
          (escrow (unwrap! (map-get? escrow-deposits {transfer-id: transfer-id}) ERR_TRANSFER_NOT_FOUND)))
        (asserts! (not (var-get contract-paused)) ERR_PAUSED)
        (asserts! (is-contract-owner) ERR_OWNER_ONLY)
        (asserts! (not (get released escrow)) ERR_INVALID_STATUS)
        (asserts! (is-eq (get status transfer) STATUS_COMPLETED) ERR_INVALID_STATUS)
        
        ;; Release escrow funds
        (try! (stx-transfer? (get amount escrow) CONTRACT_OWNER recipient))
        
        ;; Update escrow record
        (map-set escrow-deposits {transfer-id: transfer-id}
            (merge escrow {
                released: true,
                release-date: (some block-height)
            }))
        
        ;; Add to history
        (add-transfer-history transfer-id "ESCROW_RELEASED" "Escrow funds released")
        
        (ok true)))

;; Initialize contract
(begin
    (map-set authorized-approvers CONTRACT_OWNER true)
    (map-set participant-roles CONTRACT_OWNER "ADMIN")
    (ok true))
