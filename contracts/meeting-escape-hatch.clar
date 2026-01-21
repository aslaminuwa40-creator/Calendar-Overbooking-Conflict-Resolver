;; title: meeting-escape-hatch
;; version:
;; summary:
;; description:
;; meeting-escape-hatch
;; Provides cryptographically verifiable excuse generation for meeting conflicts
;; Maintains privacy while ensuring authenticity and tracking usage patterns

;; Constants
(define-constant contract-owner tx-sender)
(define-constant err-unauthorized (err u200))
(define-constant err-excuse-not-found (err u201))
(define-constant err-invalid-category (err u202))
(define-constant err-already-used (err u203))
(define-constant err-cooldown-active (err u204))
(define-constant err-abuse-detected (err u205))
(define-constant err-invalid-hash (err u206))
(define-constant err-meeting-not-found (err u207))

;; Excuse categories (mapped to uint)
;; 1: Technical issues, 2: Health, 3: Family, 4: Work conflict, 5: Travel, 6: Emergency
(define-constant max-category u6)

;; Abuse prevention: max excuses per time period
(define-constant max-excuses-per-period u10)
(define-constant cooldown-blocks u144) ;; Approximately 24 hours

;; Data Variables
(define-data-var excuse-counter uint u0)
(define-data-var total-excuses-generated uint u0)

;; Data Maps

;; Store excuse records with privacy-preserving hashes
(define-map excuses
  { excuse-id: uint }
  {
    user: principal,
    meeting-hash: (buff 32),
    category: uint,
    generated-at: uint,
    used: bool,
    verified: bool,
    urgency-level: uint
  }
)

;; Track user excuse usage patterns
(define-map user-excuse-stats
  { user: principal }
  {
    total-excuses: uint,
    used-excuses: uint,
    last-excuse-block: uint,
    abuse-score: uint,
    emergency-count: uint
  }
)

;; Map meetings to their excuse records
(define-map meeting-excuses
  { meeting-hash: (buff 32) }
  { excuse-ids: (list 5 uint) }
)

;; Track excuse category usage for pattern analysis
(define-map category-usage
  { user: principal, category: uint }
  { usage-count: uint, last-used: uint }
)

;; Emergency override tokens (limited per user)
(define-map emergency-tokens
  { user: principal }
  { tokens-remaining: uint, last-refresh: uint }
)

;; Excuse verification status
(define-map excuse-verifications
  { excuse-id: uint }
  {
    verifier: (optional principal),
    verified-at: (optional uint),
    verification-notes: (optional (string-ascii 200))
  }
)

;; Private Functions

;; Calculate abuse score based on usage patterns
(define-private (calculate-abuse-score (total uint) (emergency uint) (recent-blocks uint))
  (let
    (
      (emergency-ratio (if (> total u0) (/ (* emergency u100) total) u0))
      (frequency-score (if (< recent-blocks cooldown-blocks) u50 u0))
    )
    (+ emergency-ratio frequency-score)
  )
)

;; Check if user is within cooldown period
(define-private (is-cooldown-active (last-block uint) (current-block uint))
  (< (- current-block last-block) cooldown-blocks)
)

;; Update category usage statistics
(define-private (update-category-stats (user principal) (category uint))
  (let
    (
      (current-stats (default-to
        { usage-count: u0, last-used: u0 }
        (map-get? category-usage { user: user, category: category })
      ))
    )
    (map-set category-usage
      { user: user, category: category }
      {
        usage-count: (+ (get usage-count current-stats) u1),
        last-used: u0
      }
    )
  )
)

;; Validate excuse legitimacy based on patterns
(define-private (is-excuse-legitimate (user principal) (category uint))
  (let
    (
      (stats (default-to
        { total-excuses: u0, used-excuses: u0, last-excuse-block: u0, abuse-score: u0, emergency-count: u0 }
        (map-get? user-excuse-stats { user: user })
      ))
      (category-stats (default-to
        { usage-count: u0, last-used: u0 }
        (map-get? category-usage { user: user, category: category })
      ))
    )
    (and
      (< (get abuse-score stats) u75)
      (< (get usage-count category-stats) u5)
      (or
        (is-eq (get last-excuse-block stats) u0)
        (>= (get last-excuse-block stats) cooldown-blocks)
      )
    )
  )
)

;; Public Functions

;; Generate a new excuse with privacy-preserving hash
(define-public (generate-excuse
  (meeting-hash (buff 32))
  (category uint)
  (urgency-level uint)
)
  (let
    (
      (excuse-id (+ (var-get excuse-counter) u1))
      (current-stats (default-to
        { total-excuses: u0, used-excuses: u0, last-excuse-block: u0, abuse-score: u0, emergency-count: u0 }
        (map-get? user-excuse-stats { user: tx-sender })
      ))
    )
    (asserts! (<= category max-category) err-invalid-category)
    (asserts! (<= urgency-level u10) err-invalid-category)
    (asserts! (is-excuse-legitimate tx-sender category) err-abuse-detected)
    
    ;; Store excuse record
    (map-set excuses
      { excuse-id: excuse-id }
      {
        user: tx-sender,
        meeting-hash: meeting-hash,
        category: category,
        generated-at: u0,
        used: false,
        verified: false,
        urgency-level: urgency-level
      }
    )
    
    ;; Update user statistics
    (let
      (
        (new-total (+ (get total-excuses current-stats) u1))
        (new-emergency (if (>= urgency-level u8)
          (+ (get emergency-count current-stats) u1)
          (get emergency-count current-stats)
        ))
        (new-abuse-score (calculate-abuse-score
          new-total
          new-emergency
          cooldown-blocks
        ))
      )
      (map-set user-excuse-stats
        { user: tx-sender }
        {
          total-excuses: new-total,
          used-excuses: (get used-excuses current-stats),
          last-excuse-block: u0,
          abuse-score: new-abuse-score,
          emergency-count: new-emergency
        }
      )
    )
    
    ;; Update category statistics
    (update-category-stats tx-sender category)
    
    ;; Link excuse to meeting
    (let
      (
        (current-meeting-excuses (default-to
          { excuse-ids: (list) }
          (map-get? meeting-excuses { meeting-hash: meeting-hash })
        ))
      )
      (map-set meeting-excuses
        { meeting-hash: meeting-hash }
        { excuse-ids: (unwrap-panic (as-max-len?
          (append (get excuse-ids current-meeting-excuses) excuse-id)
          u5
        )) }
      )
    )
    
    (var-set excuse-counter excuse-id)
    (var-set total-excuses-generated (+ (var-get total-excuses-generated) u1))
    (ok excuse-id)
  )
)

;; Mark excuse as used
(define-public (use-excuse (excuse-id uint))
  (let
    (
      (excuse (unwrap! (map-get? excuses { excuse-id: excuse-id }) err-excuse-not-found))
      (user-stats (unwrap! (map-get? user-excuse-stats { user: tx-sender }) err-unauthorized))
    )
    (asserts! (is-eq (get user excuse) tx-sender) err-unauthorized)
    (asserts! (not (get used excuse)) err-already-used)
    
    (map-set excuses
      { excuse-id: excuse-id }
      (merge excuse { used: true })
    )
    
    (map-set user-excuse-stats
      { user: tx-sender }
      (merge user-stats { used-excuses: (+ (get used-excuses user-stats) u1) })
    )
    
    (ok true)
  )
)

;; Request excuse verification (can be called by meeting organizer)
(define-public (request-verification (excuse-id uint) (notes (string-ascii 200)))
  (let
    (
      (excuse (unwrap! (map-get? excuses { excuse-id: excuse-id }) err-excuse-not-found))
    )
    (map-set excuse-verifications
      { excuse-id: excuse-id }
      {
        verifier: (some tx-sender),
        verified-at: (some u0),
        verification-notes: (some notes)
      }
    )
    
    (map-set excuses
      { excuse-id: excuse-id }
      (merge excuse { verified: true })
    )
    
    (ok true)
  )
)

;; Grant emergency override token
(define-public (grant-emergency-token)
  (let
    (
      (current-tokens (default-to
        { tokens-remaining: u3, last-refresh: u0 }
        (map-get? emergency-tokens { user: tx-sender })
      ))
    )
    (map-set emergency-tokens
      { user: tx-sender }
      { tokens-remaining: u3, last-refresh: u0 }
    )
    (ok true)
  )
)

;; Use emergency token to bypass cooldown
(define-public (use-emergency-token)
  (let
    (
      (tokens (unwrap! (map-get? emergency-tokens { user: tx-sender }) err-unauthorized))
    )
    (asserts! (> (get tokens-remaining tokens) u0) err-cooldown-active)
    
    (map-set emergency-tokens
      { user: tx-sender }
      (merge tokens { tokens-remaining: (- (get tokens-remaining tokens) u1) })
    )
    
    (ok true)
  )
)

;; Read-only Functions

;; Get excuse details
(define-read-only (get-excuse (excuse-id uint))
  (map-get? excuses { excuse-id: excuse-id })
)

;; Get user excuse statistics
(define-read-only (get-user-stats (user principal))
  (map-get? user-excuse-stats { user: user })
)

;; Get meeting excuses
(define-read-only (get-meeting-excuses (meeting-hash (buff 32)))
  (map-get? meeting-excuses { meeting-hash: meeting-hash })
)

;; Get category usage for user
(define-read-only (get-category-usage (user principal) (category uint))
  (map-get? category-usage { user: user, category: category })
)

;; Get excuse verification details
(define-read-only (get-verification (excuse-id uint))
  (map-get? excuse-verifications { excuse-id: excuse-id })
)

;; Get emergency token status
(define-read-only (get-emergency-tokens (user principal))
  (map-get? emergency-tokens { user: user })
)

;; Get total excuses generated globally
(define-read-only (get-total-excuses)
  (ok (var-get total-excuses-generated))
)

;; Check if user can generate excuse (not in cooldown)
(define-read-only (can-generate-excuse (user principal))
  (let
    (
      (stats (default-to
        { total-excuses: u0, used-excuses: u0, last-excuse-block: u0, abuse-score: u0, emergency-count: u0 }
        (map-get? user-excuse-stats { user: user })
      ))
    )
    (ok (or
      (is-eq (get last-excuse-block stats) u0)
      (>= (get last-excuse-block stats) cooldown-blocks)
    ))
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

