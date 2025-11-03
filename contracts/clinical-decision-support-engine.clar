;; Clinical Decision Support Engine Contract
;; Provides urgency scoring, diagnostic suggestions, and treatment recommendations

;; Constants
(define-constant contract-owner tx-sender)
(define-constant err-owner-only (err u200))
(define-constant err-not-found (err u201))
(define-constant err-unauthorized (err u202))
(define-constant err-invalid-score (err u203))
(define-constant err-already-scored (err u204))

;; Urgency levels
(define-constant urgency-critical u5)
(define-constant urgency-high u4)
(define-constant urgency-moderate u3)
(define-constant urgency-low u2)
(define-constant urgency-routine u1)

;; Data Variables
(define-data-var assessment-counter uint u0)
(define-data-var recommendation-counter uint u0)
(define-data-var feedback-counter uint u0)

;; Data Maps

;; Store clinical assessments
(define-map clinical-assessments
  { assessment-id: uint }
  {
    study-id: uint,
    urgency-level: uint,
    risk-score: uint,
    requires-immediate-action: bool,
    assessed-by: principal,
    timestamp: uint,
    clinical-context: (string-ascii 500)
  }
)

;; Store differential diagnoses
(define-map differential-diagnoses
  { assessment-id: uint }
  {
    primary-diagnosis: (string-ascii 200),
    alternative-diagnoses: (list 5 (string-ascii 200)),
    diagnostic-confidence: uint,
    supporting-evidence: (list 5 (string-ascii 300))
  }
)

;; Store treatment recommendations
(define-map treatment-recommendations
  { recommendation-id: uint }
  {
    assessment-id: uint,
    follow-up-imaging: (list 3 (string-ascii 100)),
    additional-tests: (list 5 (string-ascii 100)),
    specialist-referrals: (list 3 (string-ascii 100)),
    treatment-priority: uint,
    estimated-timeline: uint,
    recommended-by: principal
  }
)

;; Store quantitative measurements
(define-map quantitative-analysis
  { assessment-id: uint }
  {
    tumor-size: uint,
    lesion-count: uint,
    volume-measurements: (list 3 { organ: (string-ascii 50), volume: uint }),
    density-metrics: (list 3 { region: (string-ascii 50), density: uint }),
    perfusion-data: uint
  }
)

;; Store radiologist feedback for learning
(define-map radiologist-feedback
  { feedback-id: uint }
  {
    assessment-id: uint,
    radiologist: principal,
    accuracy-rating: uint,
    false-positives: uint,
    false-negatives: uint,
    suggestions: (string-ascii 500),
    timestamp: uint
  }
)

;; Map study-id to assessment-id for quick lookup
(define-map study-assessments
  { study-id: uint }
  { assessment-id: uint }
)

;; Track assessment statistics
(define-map assessment-statistics
  { stat-type: (string-ascii 50) }
  { count: uint, total-score: uint }
)

;; Read-only functions

(define-read-only (get-assessment (assessment-id uint))
  (map-get? clinical-assessments { assessment-id: assessment-id })
)

(define-read-only (get-diagnosis (assessment-id uint))
  (map-get? differential-diagnoses { assessment-id: assessment-id })
)

(define-read-only (get-recommendation (recommendation-id uint))
  (map-get? treatment-recommendations { recommendation-id: recommendation-id })
)

(define-read-only (get-quantitative-data (assessment-id uint))
  (map-get? quantitative-analysis { assessment-id: assessment-id })
)

(define-read-only (get-feedback (feedback-id uint))
  (map-get? radiologist-feedback { feedback-id: feedback-id })
)

(define-read-only (get-assessment-by-study (study-id uint))
  (match (map-get? study-assessments { study-id: study-id })
    assessment-data (map-get? clinical-assessments { assessment-id: (get assessment-id assessment-data) })
    none
  )
)

(define-read-only (is-urgent (assessment-id uint))
  (match (map-get? clinical-assessments { assessment-id: assessment-id })
    assessment (>= (get urgency-level assessment) urgency-high)
    false
  )
)

(define-read-only (get-assessment-count)
  (var-get assessment-counter)
)

;; Public functions

;; Create clinical assessment with urgency scoring
(define-public (create-assessment
    (study-id uint)
    (urgency-level uint)
    (risk-score uint)
    (requires-immediate-action bool)
    (clinical-context (string-ascii 500)))
  (let
    (
      (assessment-id (+ (var-get assessment-counter) u1))
      (current-time stacks-block-height)
    )
    ;; Validate urgency level
    (asserts! (and (>= urgency-level u1) (<= urgency-level u5)) err-invalid-score)
    
    ;; Check if study already has assessment
    (asserts! (is-none (map-get? study-assessments { study-id: study-id })) err-already-scored)
    
    ;; Create assessment
    (map-set clinical-assessments
      { assessment-id: assessment-id }
      {
        study-id: study-id,
        urgency-level: urgency-level,
        risk-score: risk-score,
        requires-immediate-action: requires-immediate-action,
        assessed-by: tx-sender,
        timestamp: current-time,
        clinical-context: clinical-context
      }
    )
    
    ;; Link study to assessment
    (map-set study-assessments
      { study-id: study-id }
      { assessment-id: assessment-id }
    )
    
    ;; Update statistics
    (match (map-get? assessment-statistics { stat-type: "total-assessments" })
      existing-stats
        (map-set assessment-statistics
          { stat-type: "total-assessments" }
          { 
            count: (+ (get count existing-stats) u1),
            total-score: (+ (get total-score existing-stats) risk-score)
          }
        )
      (map-set assessment-statistics
        { stat-type: "total-assessments" }
        { count: u1, total-score: risk-score }
      )
    )
    
    (var-set assessment-counter assessment-id)
    (ok assessment-id)
  )
)

;; Add differential diagnosis
(define-public (add-diagnosis
    (assessment-id uint)
    (primary-diagnosis (string-ascii 200))
    (alternative-diagnoses (list 5 (string-ascii 200)))
    (diagnostic-confidence uint)
    (supporting-evidence (list 5 (string-ascii 300))))
  (let
    (
      (assessment (unwrap! (map-get? clinical-assessments { assessment-id: assessment-id }) err-not-found))
    )
    ;; Verify caller is the assessor
    (asserts! (is-eq tx-sender (get assessed-by assessment)) err-unauthorized)
    
    ;; Store diagnosis
    (map-set differential-diagnoses
      { assessment-id: assessment-id }
      {
        primary-diagnosis: primary-diagnosis,
        alternative-diagnoses: alternative-diagnoses,
        diagnostic-confidence: diagnostic-confidence,
        supporting-evidence: supporting-evidence
      }
    )
    (ok true)
  )
)

;; Add treatment recommendations
(define-public (add-treatment-recommendation
    (assessment-id uint)
    (follow-up-imaging (list 3 (string-ascii 100)))
    (additional-tests (list 5 (string-ascii 100)))
    (specialist-referrals (list 3 (string-ascii 100)))
    (treatment-priority uint)
    (estimated-timeline uint))
  (let
    (
      (recommendation-id (+ (var-get recommendation-counter) u1))
      (assessment (unwrap! (map-get? clinical-assessments { assessment-id: assessment-id }) err-not-found))
    )
    (asserts! (is-eq tx-sender (get assessed-by assessment)) err-unauthorized)
    
    (map-set treatment-recommendations
      { recommendation-id: recommendation-id }
      {
        assessment-id: assessment-id,
        follow-up-imaging: follow-up-imaging,
        additional-tests: additional-tests,
        specialist-referrals: specialist-referrals,
        treatment-priority: treatment-priority,
        estimated-timeline: estimated-timeline,
        recommended-by: tx-sender
      }
    )
    
    (var-set recommendation-counter recommendation-id)
    (ok recommendation-id)
  )
)

;; Add quantitative measurements
(define-public (add-quantitative-analysis
    (assessment-id uint)
    (tumor-size uint)
    (lesion-count uint)
    (volume-measurements (list 3 { organ: (string-ascii 50), volume: uint }))
    (density-metrics (list 3 { region: (string-ascii 50), density: uint }))
    (perfusion-data uint))
  (let
    (
      (assessment (unwrap! (map-get? clinical-assessments { assessment-id: assessment-id }) err-not-found))
    )
    (asserts! (is-eq tx-sender (get assessed-by assessment)) err-unauthorized)
    
    (map-set quantitative-analysis
      { assessment-id: assessment-id }
      {
        tumor-size: tumor-size,
        lesion-count: lesion-count,
        volume-measurements: volume-measurements,
        density-metrics: density-metrics,
        perfusion-data: perfusion-data
      }
    )
    (ok true)
  )
)

;; Submit radiologist feedback for continuous learning
(define-public (submit-feedback
    (assessment-id uint)
    (accuracy-rating uint)
    (false-positives uint)
    (false-negatives uint)
    (suggestions (string-ascii 500)))
  (let
    (
      (feedback-id (+ (var-get feedback-counter) u1))
      (current-time stacks-block-height)
    )
    ;; Validate assessment exists
    (asserts! (is-some (map-get? clinical-assessments { assessment-id: assessment-id })) err-not-found)
    
    ;; Validate rating
    (asserts! (and (>= accuracy-rating u1) (<= accuracy-rating u10)) err-invalid-score)
    
    (map-set radiologist-feedback
      { feedback-id: feedback-id }
      {
        assessment-id: assessment-id,
        radiologist: tx-sender,
        accuracy-rating: accuracy-rating,
        false-positives: false-positives,
        false-negatives: false-negatives,
        suggestions: suggestions,
        timestamp: current-time
      }
    )
    
    (var-set feedback-counter feedback-id)
    (ok feedback-id)
  )
)


;; title: clinical-decision-support-engine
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

