;; Multi-Modal Image Analyzer Contract
;; Analyzes medical images across modalities to detect abnormalities and generate radiology reports

;; Constants
(define-constant contract-owner tx-sender)
(define-constant err-owner-only (err u100))
(define-constant err-not-found (err u101))
(define-constant err-already-exists (err u102))
(define-constant err-invalid-modality (err u103))
(define-constant err-unauthorized (err u104))
(define-constant err-invalid-status (err u105))

;; Data Variables
(define-data-var study-counter uint u0)
(define-data-var radiologist-counter uint u0)

;; Data Maps

;; Store imaging studies
(define-map imaging-studies
  { study-id: uint }
  {
    patient-id: (string-ascii 64),
    modality: (string-ascii 20),
    body-part: (string-ascii 50),
    image-hash: (string-ascii 128),
    timestamp: uint,
    status: (string-ascii 20),
    radiologist: principal,
    priority-score: uint
  }
)

;; Store analysis findings
(define-map study-findings
  { study-id: uint }
  {
    abnormalities: (list 10 (string-ascii 200)),
    measurements: (list 5 { name: (string-ascii 50), value: uint, unit: (string-ascii 10) }),
    confidence-score: uint,
    critical-findings: bool,
    comparison-notes: (string-ascii 500)
  }
)

;; Store radiologist credentials
(define-map radiologists
  { radiologist-id: uint }
  {
    principal-address: principal,
    name: (string-ascii 100),
    specialty: (string-ascii 50),
    studies-reviewed: uint,
    active: bool
  }
)

;; Map radiologist principal to ID
(define-map radiologist-principals
  { principal-address: principal }
  { radiologist-id: uint }
)

;; Store prior studies for comparison
(define-map patient-history
  { patient-id: (string-ascii 64) }
  { study-ids: (list 20 uint) }
)

;; Read-only functions

(define-read-only (get-study (study-id uint))
  (map-get? imaging-studies { study-id: study-id })
)

(define-read-only (get-findings (study-id uint))
  (map-get? study-findings { study-id: study-id })
)

(define-read-only (get-radiologist (radiologist-id uint))
  (map-get? radiologists { radiologist-id: radiologist-id })
)

(define-read-only (get-radiologist-by-principal (principal-address principal))
  (match (map-get? radiologist-principals { principal-address: principal-address })
    radiologist-data (map-get? radiologists { radiologist-id: (get radiologist-id radiologist-data) })
    none
  )
)

(define-read-only (get-patient-history (patient-id (string-ascii 64)))
  (map-get? patient-history { patient-id: patient-id })
)

(define-read-only (get-study-count)
  (var-get study-counter)
)

(define-read-only (is-critical (study-id uint))
  (match (map-get? study-findings { study-id: study-id })
    findings (get critical-findings findings)
    false
  )
)

;; Public functions

;; Register a new radiologist
(define-public (register-radiologist (name (string-ascii 100)) (specialty (string-ascii 50)))
  (let
    (
      (radiologist-id (+ (var-get radiologist-counter) u1))
    )
    (asserts! (is-none (map-get? radiologist-principals { principal-address: tx-sender })) err-already-exists)
    (map-set radiologists
      { radiologist-id: radiologist-id }
      {
        principal-address: tx-sender,
        name: name,
        specialty: specialty,
        studies-reviewed: u0,
        active: true
      }
    )
    (map-set radiologist-principals
      { principal-address: tx-sender }
      { radiologist-id: radiologist-id }
    )
    (var-set radiologist-counter radiologist-id)
    (ok radiologist-id)
  )
)

;; Submit a new imaging study
(define-public (submit-study 
    (patient-id (string-ascii 64))
    (modality (string-ascii 20))
    (body-part (string-ascii 50))
    (image-hash (string-ascii 128))
    (priority-score uint))
  (let
    (
      (study-id (+ (var-get study-counter) u1))
      (current-time stacks-block-height)
    )
    ;; Verify radiologist is registered
    (asserts! (is-some (map-get? radiologist-principals { principal-address: tx-sender })) err-unauthorized)
    
    ;; Create study record
    (map-set imaging-studies
      { study-id: study-id }
      {
        patient-id: patient-id,
        modality: modality,
        body-part: body-part,
        image-hash: image-hash,
        timestamp: current-time,
        status: "pending",
        radiologist: tx-sender,
        priority-score: priority-score
      }
    )
    
    ;; Update patient history
    (match (map-get? patient-history { patient-id: patient-id })
      existing-history
        (map-set patient-history
          { patient-id: patient-id }
          { study-ids: (unwrap-panic (as-max-len? (append (get study-ids existing-history) study-id) u20)) }
        )
      (map-set patient-history
        { patient-id: patient-id }
        { study-ids: (list study-id) }
      )
    )
    
    (var-set study-counter study-id)
    (ok study-id)
  )
)

;; Add analysis findings to a study
(define-public (add-findings
    (study-id uint)
    (abnormalities (list 10 (string-ascii 200)))
    (measurements (list 5 { name: (string-ascii 50), value: uint, unit: (string-ascii 10) }))
    (confidence-score uint)
    (critical-findings bool)
    (comparison-notes (string-ascii 500)))
  (let
    (
      (study (unwrap! (map-get? imaging-studies { study-id: study-id }) err-not-found))
      (radiologist-data (unwrap! (map-get? radiologist-principals { principal-address: tx-sender }) err-unauthorized))
    )
    ;; Verify caller is the assigned radiologist
    (asserts! (is-eq tx-sender (get radiologist study)) err-unauthorized)
    
    ;; Store findings
    (map-set study-findings
      { study-id: study-id }
      {
        abnormalities: abnormalities,
        measurements: measurements,
        confidence-score: confidence-score,
        critical-findings: critical-findings,
        comparison-notes: comparison-notes
      }
    )
    
    ;; Update study status
    (map-set imaging-studies
      { study-id: study-id }
      (merge study { status: "analyzed" })
    )
    
    ;; Increment radiologist's reviewed count
    (match (map-get? radiologists { radiologist-id: (get radiologist-id radiologist-data) })
      rad-record
        (map-set radiologists
          { radiologist-id: (get radiologist-id radiologist-data) }
          (merge rad-record { studies-reviewed: (+ (get studies-reviewed rad-record) u1) })
        )
      true
    )
    
    (ok true)
  )
)

;; Update study status
(define-public (update-study-status (study-id uint) (new-status (string-ascii 20)))
  (let
    (
      (study (unwrap! (map-get? imaging-studies { study-id: study-id }) err-not-found))
    )
    (asserts! (is-eq tx-sender (get radiologist study)) err-unauthorized)
    (map-set imaging-studies
      { study-id: study-id }
      (merge study { status: new-status })
    )
    (ok true)
  )
)

;; Deactivate a radiologist (owner only)
(define-public (deactivate-radiologist (radiologist-id uint))
  (let
    (
      (radiologist (unwrap! (map-get? radiologists { radiologist-id: radiologist-id }) err-not-found))
    )
    (asserts! (is-eq tx-sender contract-owner) err-owner-only)
    (map-set radiologists
      { radiologist-id: radiologist-id }
      (merge radiologist { active: false })
    )
    (ok true)
  )
)


;; title: multi-modal-image-analyzer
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

