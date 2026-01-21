;; title: maybe-attend-speculator
;; version:
;; summary:
;; description:
;; maybe-attend-speculator
;; Manages probabilistic attendance tracking for overlapping calendar events
;; Allows users to register multiple events with confidence scores and make data-driven scheduling decisions

;; Constants
(define-constant contract-owner tx-sender)
(define-constant err-unauthorized (err u100))
(define-constant err-event-not-found (err u101))
(define-constant err-invalid-confidence (err u102))
(define-constant err-event-already-exists (err u103))
(define-constant err-invalid-priority (err u104))
(define-constant err-past-event (err u105))
(define-constant err-user-not-found (err u106))
(define-constant err-no-events (err u107))

;; Maximum confidence score (100%)
(define-constant max-confidence u100)

;; Data Variables
(define-data-var event-counter uint u0)
(define-data-var total-users uint u0)

;; Data Maps

;; Store event details with attendance confidence
(define-map events
  { event-id: uint }
  {
    owner: principal,
    title: (string-ascii 100),
    start-time: uint,
    end-time: uint,
    confidence-score: uint,
    priority: uint,
    attended: bool,
    created-at: uint
  }
)

;; Track user reputation based on attendance history
(define-map user-reputation
  { user: principal }
  {
    total-events: uint,
    attended-events: uint,
    cancelled-events: uint,
    reputation-score: uint
  }
)

;; Map overlapping events for conflict detection
(define-map event-conflicts
  { event-id: uint }
  { conflicting-events: (list 10 uint) }
)

;; Track user's active events
(define-map user-events
  { user: principal, event-id: uint }
  { active: bool }
)

;; Private Functions

;; Calculate reputation score based on attendance history
(define-private (calculate-reputation (total uint) (attended uint) (cancelled uint))
  (let
    (
      (attendance-rate (if (> total u0)
        (/ (* attended u100) total)
        u0
      ))
      (cancellation-penalty (if (> total u0)
        (/ (* cancelled u50) total)
        u0
      ))
    )
    (if (>= attendance-rate cancellation-penalty)
      (- attendance-rate cancellation-penalty)
      u0
    )
  )
)

;; Check if two time ranges overlap
(define-private (times-overlap (start1 uint) (end1 uint) (start2 uint) (end2 uint))
  (or
    (and (>= start1 start2) (< start1 end2))
    (and (>= start2 start1) (< start2 end1))
  )
)

;; Update user reputation after event conclusion
(define-private (update-user-reputation (user principal) (attended bool) (cancelled bool))
  (let
    (
      (current-rep (default-to
        { total-events: u0, attended-events: u0, cancelled-events: u0, reputation-score: u0 }
        (map-get? user-reputation { user: user })
      ))
      (new-total (+ (get total-events current-rep) u1))
      (new-attended (if attended (+ (get attended-events current-rep) u1) (get attended-events current-rep)))
      (new-cancelled (if cancelled (+ (get cancelled-events current-rep) u1) (get cancelled-events current-rep)))
      (new-score (calculate-reputation new-total new-attended new-cancelled))
    )
    (map-set user-reputation
      { user: user }
      {
        total-events: new-total,
        attended-events: new-attended,
        cancelled-events: new-cancelled,
        reputation-score: new-score
      }
    )
  )
)

;; Public Functions

;; Register a new event with attendance confidence
(define-public (register-event
  (title (string-ascii 100))
  (start-time uint)
  (end-time uint)
  (confidence-score uint)
  (priority uint)
)
  (let
    (
      (event-id (+ (var-get event-counter) u1))
    )
    (asserts! (<= confidence-score max-confidence) err-invalid-confidence)
    (asserts! (<= priority u10) err-invalid-priority)
    (asserts! (> end-time start-time) err-past-event)
    
    (map-set events
      { event-id: event-id }
      {
        owner: tx-sender,
        title: title,
        start-time: start-time,
        end-time: end-time,
        confidence-score: confidence-score,
        priority: priority,
        attended: false,
        created-at: u0
      }
    )
    
    (map-set user-events
      { user: tx-sender, event-id: event-id }
      { active: true }
    )
    
    (var-set event-counter event-id)
    (ok event-id)
  )
)

;; Update confidence score for an existing event
(define-public (update-confidence (event-id uint) (new-confidence uint))
  (let
    (
      (event (unwrap! (map-get? events { event-id: event-id }) err-event-not-found))
    )
    (asserts! (is-eq (get owner event) tx-sender) err-unauthorized)
    (asserts! (<= new-confidence max-confidence) err-invalid-confidence)
    
    (map-set events
      { event-id: event-id }
      (merge event { confidence-score: new-confidence })
    )
    (ok true)
  )
)

;; Mark event as attended and update reputation
(define-public (mark-attended (event-id uint))
  (let
    (
      (event (unwrap! (map-get? events { event-id: event-id }) err-event-not-found))
    )
    (asserts! (is-eq (get owner event) tx-sender) err-unauthorized)
    
    (map-set events
      { event-id: event-id }
      (merge event { attended: true })
    )
    
    (update-user-reputation tx-sender true false)
    (ok true)
  )
)

;; Cancel event and update reputation
(define-public (cancel-event (event-id uint))
  (let
    (
      (event (unwrap! (map-get? events { event-id: event-id }) err-event-not-found))
    )
    (asserts! (is-eq (get owner event) tx-sender) err-unauthorized)
    
    (map-set user-events
      { user: tx-sender, event-id: event-id }
      { active: false }
    )
    
    (update-user-reputation tx-sender false true)
    (ok true)
  )
)

;; Record event conflicts for decision making
(define-public (add-conflict (event-id uint) (conflicting-event-id uint))
  (let
    (
      (event (unwrap! (map-get? events { event-id: event-id }) err-event-not-found))
      (conflict-event (unwrap! (map-get? events { event-id: conflicting-event-id }) err-event-not-found))
      (current-conflicts (default-to
        { conflicting-events: (list) }
        (map-get? event-conflicts { event-id: event-id })
      ))
    )
    (asserts! (is-eq (get owner event) tx-sender) err-unauthorized)
    (asserts! (times-overlap
      (get start-time event)
      (get end-time event)
      (get start-time conflict-event)
      (get end-time conflict-event)
    ) err-event-not-found)
    
    (map-set event-conflicts
      { event-id: event-id }
      { conflicting-events: (unwrap-panic (as-max-len?
        (append (get conflicting-events current-conflicts) conflicting-event-id)
        u10
      )) }
    )
    (ok true)
  )
)

;; Read-only Functions

;; Get event details
(define-read-only (get-event (event-id uint))
  (map-get? events { event-id: event-id })
)

;; Get user reputation
(define-read-only (get-reputation (user principal))
  (map-get? user-reputation { user: user })
)

;; Get event conflicts
(define-read-only (get-conflicts (event-id uint))
  (map-get? event-conflicts { event-id: event-id })
)

;; Check if user has active event
(define-read-only (is-event-active (user principal) (event-id uint))
  (default-to
    { active: false }
    (map-get? user-events { user: user, event-id: event-id })
  )
)

;; Get total number of events
(define-read-only (get-event-count)
  (ok (var-get event-counter))
)

;; Calculate optimal event choice based on confidence and priority
(define-read-only (calculate-optimal-choice (event-id-1 uint) (event-id-2 uint))
  (let
    (
      (event1 (unwrap! (map-get? events { event-id: event-id-1 }) err-event-not-found))
      (event2 (unwrap! (map-get? events { event-id: event-id-2 }) err-event-not-found))
      (score1 (+ (* (get confidence-score event1) u2) (* (get priority event1) u10)))
      (score2 (+ (* (get confidence-score event2) u2) (* (get priority event2) u10)))
    )
    (ok (if (> score1 score2) event-id-1 event-id-2))
  )
)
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

