open Dovetail_core

type t = {
  kept : (Scalar.value, unit) Hashtbl.t;
  mutable has_run : bool;
  mutable is_complete : bool;
}

let create () =
  { kept = Hashtbl.create 16; has_run = false; is_complete = false }

(* Read [subquery_values], keeping each one, until one equals [sought]. True
   if one did; false if every value was read without a match. *)
let read_until_found values sought subquery_values =
  Seq.exists
    (fun value ->
      Hashtbl.replace values.kept value ();
      value = sought)
    subquery_values

(* Read and keep every one of [subquery_values]. *)
let read_all values subquery_values =
  Seq.iter (fun value -> Hashtbl.replace values.kept value ()) subquery_values;
  true

(* The first run stops at the first match. Without one, every value has been
   read. *)
let run_first values ~run sought =
  values.has_run <- true;
  let is_found = run (read_until_found values sought) in
  if not is_found then values.is_complete <- true;
  is_found

(* The second run reads every value, so the kept values answer every later
   question. *)
let run_second values ~run sought =
  let _read_everything = run (read_all values) in
  values.is_complete <- true;
  Hashtbl.mem values.kept sought

let contains values ~run sought =
  if Hashtbl.mem values.kept sought then true
  else if values.is_complete then false
  else if not values.has_run then run_first values ~run sought
  else run_second values ~run sought
