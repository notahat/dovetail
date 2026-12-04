open Dovetail_core

(* How much of the subquery has been read: nothing yet, the values up to the
   first run's match, or every value. *)
type progress = Not_run | Partly_read | Complete
type t = { kept : (Scalar.value, unit) Hashtbl.t; mutable progress : progress }

let create () = { kept = Hashtbl.create 16; progress = Not_run }

(* Read [subquery_values], keeping each one, until one equals [sought]. True
   if one did; false if every value was read without a match. *)
let read_until_found values sought subquery_values =
  Seq.exists
    (fun value ->
      Hashtbl.replace values.kept value ();
      value = sought)
    subquery_values

(* Read and keep every one of [subquery_values]. True if one equals
   [sought]. *)
let read_all values sought subquery_values =
  Seq.fold_left
    (fun is_found value ->
      Hashtbl.replace values.kept value ();
      is_found || value = sought)
    false subquery_values

(* The first run stops at the first match. Without one, every value has been
   read. *)
let run_first values ~run sought =
  let is_found = run (read_until_found values sought) in
  values.progress <- (if is_found then Partly_read else Complete);
  is_found

(* The second run reads every value, so the kept values answer every later
   question. *)
let run_second values ~run sought =
  let is_found = run (read_all values sought) in
  values.progress <- Complete;
  is_found

let contains values ~run sought =
  if Hashtbl.mem values.kept sought then true
  else
    match values.progress with
    | Not_run -> run_first values ~run sought
    | Partly_read -> run_second values ~run sought
    | Complete -> false
