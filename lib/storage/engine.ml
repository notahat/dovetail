type environment = Lmdb.Env.t
type -'perm transaction = 'perm Lmdb.Txn.t constraint 'perm = [< `Read | `Write ]
type map = (string, string, [ `Uni ]) Lmdb.Map.t

let open_environment ?(map_size = 1 lsl 30) ?(max_maps = 4096) path =
  if not (Sys.file_exists path) then Unix.mkdir path 0o755;
  Lmdb.Env.create Lmdb.Rw ~map_size ~max_maps path

let close_environment = Lmdb.Env.close

(* Run [body] in a transaction of [mode]. [Lmdb.Txn.go] aborts the
   transaction when [body] raises, and returns [None] only when [body] calls
   [Lmdb.Txn.abort], which we never do, so that arm is an internal invariant.

   The binding reports storage running out of room, and its other failures,
   as its own exceptions. Those become [Failure] here so the REPL reports them
   like any other error instead of ending the session. *)
let with_transaction mode environment body =
  match Lmdb.Txn.go mode environment body with
  | Some result -> result
  | None -> assert false
  | exception Lmdb.Map_full ->
      failwith "Engine.with_transaction: the database is full"
  | exception Lmdb.Error code ->
      failwith
        (Format.asprintf "Engine.with_transaction: %a" Lmdb.pp_error code)

let with_read_transaction environment body =
  with_transaction Lmdb.Ro environment body

let with_write_transaction environment body =
  with_transaction Lmdb.Rw environment body

let open_map environment transaction ~name =
  match
    Lmdb.Map.open_existing Nodup ~key:Lmdb.Conv.string ~value:Lmdb.Conv.string
      ~txn:transaction ~name environment
  with
  | map -> Some map
  | exception Lmdb.Not_found -> None

let create_map environment transaction ~name =
  Lmdb.Map.create Nodup ~key:Lmdb.Conv.string ~value:Lmdb.Conv.string
    ~txn:transaction ~name environment

(* [Lmdb.Map.drop ~delete:true] destroys the subDB; opening it with
   [open_map] first both turns "no such subDB" into a clear
   [Invalid_argument] and gives [drop] the map handle it needs. *)
let drop_map environment transaction ~name =
  match open_map environment transaction ~name with
  | Some map -> Lmdb.Map.drop ~txn:transaction ~delete:true map
  | None ->
      invalid_arg (Printf.sprintf "Engine.drop_map: unknown subDB %S" name)

let max_key_length = 511

let put map transaction ~key ~value =
  Lmdb.Map.set map ~txn:transaction key value

let get map transaction ~key =
  match Lmdb.Map.get map ~txn:transaction key with
  | value -> Some value
  | exception Lmdb.Not_found -> None

let count_keys map transaction = (Lmdb.Map.stat ~txn:transaction map).entries

(* The lmdb binding raises [Lmdb.Not_found] when the key is absent; that
   becomes a clear [Invalid_argument], as in [drop_map]. *)
let delete map transaction ~key =
  match Lmdb.Map.remove map ~txn:transaction key with
  | () -> ()
  | exception Lmdb.Not_found ->
      invalid_arg (Printf.sprintf "Engine.delete: key %S is not bound" key)

(* Open a cursor for the duration of [continue] and expose a one-shot
   sequence that pulls each pair lazily.

   The dispenser walks a three-state machine: [`Before_first] is the
   initial state, and the first pull moves the cursor to [start];
   [`Active] means at least one pair has been yielded and subsequent
   pulls use [Cursor.next]; [`Exhausted] is terminal, reached at [stop] or
   when either cursor call raises [Lmdb.Not_found], and pins [None] for the
   rest of the sequence. The lmdb package doesn't expose a cursor
   reset, so re-iteration is not supported -- once [`Exhausted], that's
   it. *)
let with_iter_seq ?(start = "") ?stop map transaction continue =
  let transaction = (transaction :> [ `Read ] Lmdb.Txn.t) in
  let is_before_stop key =
    match stop with None -> true | Some stop -> String.compare key stop < 0
  in
  Lmdb.Cursor.go Lmdb.Ro ~txn:transaction map (fun cursor ->
      let state = ref `Before_first in
      (* LMDB can't seek to an empty key. *)
      let move_to_start () =
        if start = "" then Lmdb.Cursor.first cursor
        else Lmdb.Cursor.seek_range cursor start
      in
      let pull move =
        match move () with
        | (key, _value) as pair when is_before_stop key ->
            state := `Active;
            Some pair
        | _ | (exception Lmdb.Not_found) ->
            state := `Exhausted;
            None
      in
      let next_pair () =
        match !state with
        | `Exhausted -> None
        | `Before_first -> pull move_to_start
        | `Active -> pull (fun () -> Lmdb.Cursor.next cursor)
      in
      continue (Seq.of_dispenser next_pair))
