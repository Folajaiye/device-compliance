;; Medical Device Regulatory Compliance Tracker
;; Version: 1.0.1 - FDA and regulatory body compliance management with input validation

;; Constants
(define-constant CONTRACT-OWNER tx-sender)
(define-constant ERR-ADMIN-ONLY (err u100))
(define-constant ERR-DEVICE-NOT-FOUND (err u101))
(define-constant ERR-VALIDATION-FAILED (err u102))
(define-constant ERR-INVALID-STATUS (err u103))
(define-constant ERR-COMPLIANCE-VIOLATION (err u104))
(define-constant ERR-ALREADY-REGISTERED (err u105))
;; Added error constant for invalid input
(define-constant ERR-INVALID-INPUT (err u106))

;; Data Variables
(define-data-var next-device-id uint u1)
(define-data-var registry-active bool false)

;; Compliance States
(define-constant STATUS-PRE-SUBMISSION u0)
(define-constant STATUS-UNDER-REVIEW u1)
(define-constant STATUS-APPROVED u2)
(define-constant STATUS-CONDITIONAL u3)
(define-constant STATUS-REJECTED u4)
(define-constant STATUS-WITHDRAWN u5)
(define-constant STATUS-SUSPENDED u6)

;; Reviewer Authority Levels
(define-constant LEVEL-INSPECTOR u1)
(define-constant LEVEL-COMPLIANCE-OFFICER u2)
(define-constant LEVEL-REGULATORY-DIRECTOR u3)

;; Data Maps
(define-map regulatory-reviewers principal {
    authority-level: uint,
    agency-name: (string-ascii 256),
    appointment-date: uint,
    is-authorized: bool,
    review-count: uint,
    suspension-flag: bool
})

(define-map medical-devices uint {
    device-id: uint,
    device-name: (string-ascii 256),
    manufacturer: principal,
    classification: (string-ascii 64),
    predicate-device: (string-ascii 128),
    submission-date: uint,
    compliance-status: uint,
    last-review-date: uint,
    next-audit-date: uint,
    warning-count: uint,
    is-market-approved: bool,
    k-number: (string-ascii 32)
})

(define-map compliance-documentation uint (list 40 {
    doc-hash: (buff 32),
    doc-type: (string-ascii 128),
    submitted-by: principal,
    submission-date: uint,
    is-verified: bool,
    reviewed-by: principal
}))

(define-map audit-trail uint (list 50 {
    compliance-status: uint,
    timestamp: uint,
    reviewer: principal,
    action: (string-ascii 256),
    result: bool
}))

(define-map manufacturer-compliance principal {
    company-name: (string-ascii 256),
    registration-date: uint,
    total-submissions: uint,
    approval-rate: uint,
    warning-score: uint,
    is-compliant: bool
})

;; Private Functions

(define-private (has-reviewer-authority (reviewer principal) (required-level uint))
    (match (map-get? regulatory-reviewers reviewer)
        reviewer-info (and
            (>= (get authority-level reviewer-info) required-level)
            (get is-authorized reviewer-info)
            (not (get suspension-flag reviewer-info))
        )
        false
    )
)

(define-private (is-manufacturer-owner (device-id uint) (manufacturer principal))
    (match (map-get? medical-devices device-id)
        device (is-eq (get manufacturer device) manufacturer)
        false
    )
)

(define-private (is-valid-status-change (current-status uint) (new-status uint))
    (or
        (and (is-eq current-status STATUS-PRE-SUBMISSION) (is-eq new-status STATUS-UNDER-REVIEW))
        (and (is-eq current-status STATUS-UNDER-REVIEW) (is-eq new-status STATUS-APPROVED))
        (and (is-eq current-status STATUS-UNDER-REVIEW) (is-eq new-status STATUS-CONDITIONAL))
        (and (is-eq current-status STATUS-UNDER-REVIEW) (is-eq new-status STATUS-REJECTED))
        (and (is-eq current-status STATUS-APPROVED) (is-eq new-status STATUS-SUSPENDED))
        (and (is-eq current-status STATUS-APPROVED) (is-eq new-status STATUS-WITHDRAWN))
        (and (is-eq current-status STATUS-CONDITIONAL) (is-eq new-status STATUS-APPROVED))
    )
)

(define-private (log-audit-event (device-id uint) (status uint) (action (string-ascii 256)) (result bool))
    (let ((current-audit (default-to (list) (map-get? audit-trail device-id))))
        (let ((entry {
            compliance-status: status,
            timestamp: stacks-block-height,
            reviewer: tx-sender,
            action: action,
            result: result
        }))
            (match (as-max-len? (append current-audit entry) u50)
                updated-audit (map-set audit-trail device-id updated-audit)
                false
            )
        )
    )
)

;; Added input validation helper functions
(define-private (is-valid-string (str-val (string-ascii 256)) (min-len uint) (max-len uint))
    (let ((str-length (len str-val)))
        (and (>= str-length min-len) (<= str-length max-len))
    )
)

(define-private (is-valid-short-string (str-val (string-ascii 128)) (min-len uint) (max-len uint))
    (let ((str-length (len str-val)))
        (and (>= str-length min-len) (<= str-length max-len))
    )
)

(define-private (is-valid-device-id (device-id uint))
    (and (> device-id u0) (< device-id (var-get next-device-id)))
)

;; Public Functions

(define-public (initialize-compliance-registry)
    (begin
        (asserts! (is-eq tx-sender CONTRACT-OWNER) ERR-ADMIN-ONLY)
        (asserts! (not (var-get registry-active)) ERR-ALREADY-REGISTERED)
        (var-set registry-active true)
        (map-set regulatory-reviewers CONTRACT-OWNER {
            authority-level: LEVEL-REGULATORY-DIRECTOR,
            agency-name: "FDA-registry",
            appointment-date: stacks-block-height,
            is-authorized: true,
            review-count: u0,
            suspension-flag: false
        })
        (print { event: "compliance-registry-initialized" })
        (ok true)
    )
)

(define-public (appoint-regulatory-reviewer
    (reviewer principal)
    (authority-level uint)
    (agency-name (string-ascii 256))
)
    (begin
        (asserts! (has-reviewer-authority tx-sender LEVEL-REGULATORY-DIRECTOR) ERR-ADMIN-ONLY)
        (asserts! (and (>= authority-level u1) (<= authority-level u3)) ERR-VALIDATION-FAILED)
        ;; Added validation for agency-name input before use
        (asserts! (is-valid-string agency-name u1 u256) ERR-INVALID-INPUT)
        (asserts! (is-none (map-get? regulatory-reviewers reviewer)) ERR-ALREADY-REGISTERED)
        
        (map-set regulatory-reviewers reviewer {
            authority-level: authority-level,
            agency-name: agency-name,
            appointment-date: stacks-block-height,
            is-authorized: true,
            review-count: u0,
            suspension-flag: false
        })
        
        (print {
            event: "reviewer-appointed",
            reviewer: reviewer,
            level: authority-level
        })
        (ok true)
    )
)

(define-public (register-manufacturer (company-name (string-ascii 256)))
    (begin
        ;; Added validation for company-name input before use
        (asserts! (is-valid-string company-name u1 u256) ERR-INVALID-INPUT)
        (asserts! (is-none (map-get? manufacturer-compliance tx-sender)) ERR-ALREADY-REGISTERED)
        
        (map-set manufacturer-compliance tx-sender {
            company-name: company-name,
            registration-date: stacks-block-height,
            total-submissions: u0,
            approval-rate: u0,
            warning-score: u0,
            is-compliant: true
        })
        
        (print {
            event: "manufacturer-registered",
            manufacturer: tx-sender,
            company: company-name
        })
        (ok true)
    )
)

(define-public (submit-device-for-review
    (device-name (string-ascii 256))
    (classification (string-ascii 64))
    (predicate-device (string-ascii 128))
    (k-number (string-ascii 32))
)
    (let ((device-id (var-get next-device-id)))
        (begin
            (asserts! (is-some (map-get? manufacturer-compliance tx-sender)) ERR-VALIDATION-FAILED)
            ;; Added validation for all string inputs before use
            (asserts! (is-valid-string device-name u1 u256) ERR-INVALID-INPUT)
            (asserts! (is-valid-short-string classification u1 u64) ERR-INVALID-INPUT)
            (asserts! (is-valid-short-string predicate-device u1 u128) ERR-INVALID-INPUT)
            (asserts! (is-valid-short-string k-number u1 u32) ERR-INVALID-INPUT)
            
            (map-set medical-devices device-id {
                device-id: device-id,
                device-name: device-name,
                manufacturer: tx-sender,
                classification: classification,
                predicate-device: predicate-device,
                submission-date: stacks-block-height,
                compliance-status: STATUS-PRE-SUBMISSION,
                last-review-date: stacks-block-height,
                next-audit-date: (+ stacks-block-height u52560),
                warning-count: u0,
                is-market-approved: false,
                k-number: k-number
            })
            
            (log-audit-event device-id STATUS-PRE-SUBMISSION "device-submitted-for-review" true)
            
            (match (map-get? manufacturer-compliance tx-sender)
                mfg (map-set manufacturer-compliance tx-sender (merge mfg {
                    total-submissions: (+ (get total-submissions mfg) u1)
                }))
                false
            )
            
            (var-set next-device-id (+ device-id u1))
            
            (print {
                event: "device-submitted",
                device-id: device-id,
                device-name: device-name,
                manufacturer: tx-sender
            })
            (ok device-id)
        )
    )
)

(define-public (review-device-compliance (device-id uint) (new-status uint))
    ;; Added validation for device-id and new-status inputs before use
    (begin
        (asserts! (is-valid-device-id device-id) ERR-VALIDATION-FAILED)
        (asserts! (and (>= new-status u0) (<= new-status u6)) ERR-VALIDATION-FAILED)
        
        (match (map-get? medical-devices device-id)
            device (begin
                (asserts! (has-reviewer-authority tx-sender LEVEL-INSPECTOR) ERR-ADMIN-ONLY)
                (asserts! (is-valid-status-change (get compliance-status device) new-status) ERR-INVALID-STATUS)
                
                (map-set medical-devices device-id (merge device {
                    compliance-status: new-status,
                    last-review-date: stacks-block-height,
                    is-market-approved: (is-eq new-status STATUS-APPROVED)
                }))
                
                (log-audit-event device-id new-status "compliance-review-completed" true)
                
                (match (map-get? regulatory-reviewers tx-sender)
                    reviewer (map-set regulatory-reviewers tx-sender (merge reviewer {
                        review-count: (+ (get review-count reviewer) u1)
                    }))
                    false
                )
                
                (print {
                    event: "device-reviewed",
                    device-id: device-id,
                    new-status: new-status,
                    reviewed-by: tx-sender
                })
                (ok true)
            )
            ERR-DEVICE-NOT-FOUND
        )
    )
)

(define-public (submit-compliance-document
    (device-id uint)
    (doc-hash (buff 32))
    (doc-type (string-ascii 128))
)
    (begin
        ;; Added validation for device-id and doc-type inputs before use
        (asserts! (is-valid-device-id device-id) ERR-VALIDATION-FAILED)
        (asserts! (is-valid-short-string doc-type u1 u128) ERR-INVALID-INPUT)
        
        (match (map-get? medical-devices device-id)
            device (begin
                (asserts! (is-manufacturer-owner device-id tx-sender) ERR-VALIDATION-FAILED)
                
                (let ((current-docs (default-to (list) (map-get? compliance-documentation device-id))))
                    (let ((new-doc {
                        doc-hash: doc-hash,
                        doc-type: doc-type,
                        submitted-by: tx-sender,
                        submission-date: stacks-block-height,
                        is-verified: false,
                        reviewed-by: tx-sender
                    }))
                        (match (as-max-len? (append current-docs new-doc) u40)
                            updated-docs (begin
                                (map-set compliance-documentation device-id updated-docs)
                                (print {
                                    event: "compliance-document-submitted",
                                    device-id: device-id,
                                    doc-type: doc-type
                                })
                                (ok true)
                            )
                            (ok false)
                        )
                    )
                )
            )
            ERR-DEVICE-NOT-FOUND
        )
    )
)

(define-public (flag-compliance-warning (device-id uint) (reason (string-ascii 256)))
    ;; Added validation for device-id and reason inputs before use
    (begin
        (asserts! (is-valid-device-id device-id) ERR-VALIDATION-FAILED)
        (asserts! (is-valid-string reason u1 u256) ERR-INVALID-INPUT)
        
        (match (map-get? medical-devices device-id)
            device (begin
                (asserts! (has-reviewer-authority tx-sender LEVEL-COMPLIANCE-OFFICER) ERR-ADMIN-ONLY)
                
                (map-set medical-devices device-id (merge device {
                    warning-count: (+ (get warning-count device) u1)
                }))
                
                (log-audit-event device-id (get compliance-status device) reason false)
                
                (match (map-get? manufacturer-compliance (get manufacturer device))
                    mfg (map-set manufacturer-compliance (get manufacturer device) (merge mfg {
                        warning-score: (+ (get warning-score mfg) u1)
                    }))
                    false
                )
                
                (print {
                    event: "compliance-warning-issued",
                    device-id: device-id,
                    reason: reason
                })
                (ok true)
            )
            ERR-DEVICE-NOT-FOUND
        )
    )
)

(define-public (suspend-device-market-approval (device-id uint) (suspension-reason (string-ascii 256)))
    ;; Added validation for device-id and suspension-reason inputs before use
    (begin
        (asserts! (is-valid-device-id device-id) ERR-VALIDATION-FAILED)
        (asserts! (is-valid-string suspension-reason u1 u256) ERR-INVALID-INPUT)
        
        (match (map-get? medical-devices device-id)
            device (begin
                (asserts! (has-reviewer-authority tx-sender LEVEL-REGULATORY-DIRECTOR) ERR-ADMIN-ONLY)
                (asserts! (is-eq (get is-market-approved device) true) ERR-COMPLIANCE-VIOLATION)
                
                (map-set medical-devices device-id (merge device {
                    compliance-status: STATUS-SUSPENDED,
                    is-market-approved: false
                }))
                
                (log-audit-event device-id STATUS-SUSPENDED suspension-reason true)
                
                (print {
                    event: "device-approval-suspended",
                    device-id: device-id,
                    reason: suspension-reason
                })
                (ok true)
            )
            ERR-DEVICE-NOT-FOUND
        )
    )
)

;; Read-only Functions

(define-read-only (get-device-status (device-id uint))
    (map-get? medical-devices device-id)
)

(define-read-only (get-reviewer-info (reviewer principal))
    (map-get? regulatory-reviewers reviewer)
)

(define-read-only (get-device-documentation (device-id uint))
    (map-get? compliance-documentation device-id)
)

(define-read-only (get-device-audit-log (device-id uint))
    (map-get? audit-trail device-id)
)

(define-read-only (get-manufacturer-profile (manufacturer principal))
    (map-get? manufacturer-compliance manufacturer)
)

(define-read-only (get-total-devices)
    (- (var-get next-device-id) u1)
)

(define-read-only (device-exists (device-id uint))
    (is-some (map-get? medical-devices device-id))
)

(define-read-only (is-device-approved (device-id uint))
    (match (map-get? medical-devices device-id)
        device (and
            (is-eq (get compliance-status device) STATUS-APPROVED)
            (get is-market-approved device)
        )
        false
    )
)
