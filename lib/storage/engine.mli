(** LMDB environment, transactions, and named byte-keyed maps.

    [Engine] is the thin layer above the [lmdb] package that fixes a single
    shape for the rest of dovetail to talk against: every key and every value is
    a [string] of bytes. Encoding and decoding live above this layer. Kinds,
    rows, and the catalog do not appear here.

    Transactions are scope-bound via {!with_read_transaction} and
    {!with_write_transaction}. A transaction is alive only inside its callback;
    cursors and dispensers backed by the transaction become invalid as soon as
    the callback returns. *)

type environment
(** A handle to an LMDB environment. *)

type -'perm transaction constraint 'perm = [< `Read | `Write ]
(** A transaction handle, parameterised by its permissions. *)

type map
(** A handle to a named byte-keyed subDB (LMDB's named sub-database) within an
    environment. *)

val open_environment : ?map_size:int -> ?max_maps:int -> string -> environment
(** [open_environment path] opens (creating [path] as a directory if necessary)
    an LMDB environment. The returned environment must be closed with
    {!close_environment} on shutdown. Raises [Unix.Unix_error] if [path] doesn't
    exist and can't be made, as when its parent is missing, and the [lmdb]
    binding's own exception if LMDB can't open it.

    @param map_size virtual address space size in bytes; default 1 GiB.
    @param max_maps
      maximum number of named subDBs the environment can hold; default 4096. *)

val close_environment : environment -> unit
(** [close_environment environment] closes the environment, after which it can't
    be used. Call it only when no transaction is running in it; the
    [with_*_transaction] functions end theirs before they return. *)

val with_read_transaction : environment -> ([ `Read ] transaction -> 'a) -> 'a
(** [with_read_transaction environment body] runs [body] in a read-only
    transaction. The transaction aborts (and any cursors created against it
    become invalid) when [body] returns or raises. Re-raises if [body] raises,
    except that an LMDB failure is re-raised as [Failure], as for
    {!with_write_transaction}. *)

val with_write_transaction :
  environment -> ([ `Read | `Write ] transaction -> 'a) -> 'a
(** [with_write_transaction environment body] runs [body] in a read-write
    transaction. The transaction commits when [body] returns normally; if [body]
    raises, the transaction aborts and the exception is re-raised.

    An LMDB failure inside the transaction, such as the database reaching
    {!open_environment}'s [map_size] or holding [max_maps] subDBs already,
    aborts the transaction and raises [Failure] with an
    [Engine.with_transaction:] prefix, as in
    [Engine.with_transaction: the database is full], so a caller handles it like
    any other failed query. *)

val open_map :
  environment -> [> `Read ] transaction -> name:string -> map option
(** [open_map environment transaction ~name] returns the named subDB, or [None]
    if no such subDB exists in the environment. Safe to call inside a read
    transaction. *)

val create_map :
  environment -> [ `Read | `Write ] transaction -> name:string -> map
(** [create_map environment transaction ~name] opens the named subDB, creating
    it if it does not exist. Must be called inside a read-write transaction. *)

val drop_map :
  environment -> [ `Read | `Write ] transaction -> name:string -> unit
(** [drop_map environment transaction ~name] destroys the named subDB, including
    every key it holds. Raises [Invalid_argument] if no subDB by that name
    exists: this is a precondition the caller is expected to have enforced (e.g.
    {!Table.drop}'s check that the table is in the catalog). Must be called
    inside a read-write transaction. *)

val max_key_length : int
(** The most bytes LMDB allows in a key. LMDB only reports its limit for an open
    environment. The limit is a constant here so that callers don't need one. *)

val put :
  map -> [ `Read | `Write ] transaction -> key:string -> value:string -> unit
(** [put map transaction ~key ~value] writes [key]→[value], silently overwriting
    any existing value at [key].

    Pre: [key] isn't empty, and is no longer than {!max_key_length}. LMDB
    rejects any other key, which raises [Failure] as for
    {!with_write_transaction}. *)

val get : map -> [> `Read ] transaction -> key:string -> string option
(** [get map transaction ~key] returns [Some v] if [key] is bound, else [None].
    A key longer than {!max_key_length} is never bound. *)

val delete : map -> [ `Read | `Write ] transaction -> key:string -> unit
(** [delete map transaction ~key] removes [key] from [map]. Raises
    [Invalid_argument] if [key] is not bound: a caller deletes a key it knows is
    there. Must be called inside a read-write transaction. *)

val count_keys : map -> [> `Read ] transaction -> int
(** [count_keys map transaction] returns how many keys [map] holds. LMDB keeps
    the count, so this doesn't read the keys. *)

val with_iter_seq :
  ?start:string ->
  ?stop:string ->
  map ->
  [> `Read ] transaction ->
  ((string * string) Seq.t -> 'a) ->
  'a
(** [with_iter_seq ?start ?stop map transaction continue] opens a cursor over
    [map] and invokes [continue] with a one-shot sequence that pulls key-value
    pairs in key order directly from the live cursor.

    The sequence begins with the first key at or after [start], and ends before
    the first key at or after [stop]. Without them, it begins with the first key
    and ends with the last. Neither has to be a key of [map], or short enough to
    be one. Pairs outside the range aren't read, except the one that ends it.

    The sequence is only valid inside [continue]; using it after [continue]
    returns is undefined behaviour. The sequence is one-shot: once exhausted,
    re-iterating yields nothing. Partial consumption (returning from [continue]
    without draining the sequence) is safe -- the cursor and any remaining state
    are torn down when [continue] returns. *)
