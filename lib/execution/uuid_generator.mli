(** Makes the UUIDs that tables generate for new rows.

    They're version 7 UUIDs: the current time in milliseconds, then a counter
    for those made in the same millisecond, then random bits. So each one sorts
    after the last, and new rows go at the end of a table keyed by them. The
    order isn't a promise: if the system clock is set back, later UUIDs sort
    before earlier ones. They still don't repeat, because of the random bits.

    This is the one part of evaluation whose results can't be predicted, since
    it reads the clock and random numbers. {!make} takes both as arguments, so
    tests can control them, and {!generate} uses the real ones.

    The random bits come from OCaml's [Random], which someone determined could
    predict. That's fine for telling rows apart, but a generated UUID shouldn't
    be used as a secret, such as a password reset token. *)

val make : now_ms:(unit -> int64) -> Random.State.t -> unit -> Uuidm.t
(** [make ~now_ms random_state] is a new generator, a function that gives a
    different UUID each time it's called. [now_ms] gives the time in
    milliseconds since 1970. When more than 4,096 UUIDs are wanted in one
    millisecond, the generator calls [now_ms] until the time changes, so a clock
    that stands still would stop it returning. *)

val generate : unit -> Uuidm.t
(** [generate ()] is a new UUID from the generator that the whole process
    shares. Sharing one keeps UUIDs in order from one query to the next, even
    within a millisecond. *)
