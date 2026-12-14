let make ~now_ms random_state =
  let try_to_generate = Uuidm.v7_monotonic_gen ~now_ms random_state in
  let rec generate () =
    match try_to_generate () with
    | Some uuid -> uuid
    (* This millisecond's counter has run out, so wait for the next one. *)
    | None -> generate ()
  in
  generate

let now_ms () = Int64.of_float (Unix.gettimeofday () *. 1000.)

(* Made on first use, so that a process that generates nothing doesn't read
   the system's randomness. *)
let shared_generator = lazy (make ~now_ms (Random.State.make_self_init ()))
let generate () = Lazy.force shared_generator ()
