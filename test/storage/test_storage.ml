(** Tests for [Storage]. *)

open Test_helpers
module Storage = Dovetail_storage

let test_round_trip () =
  with_temp_directory @@ fun directory ->
  with_environment directory @@ fun environment ->
  Storage.Engine.with_write_transaction environment (fun transaction ->
      let map =
        Storage.Engine.create_map environment transaction ~name:"test"
      in
      Storage.Engine.put map transaction ~key:"hello" ~value:"world";
      Storage.Engine.put map transaction ~key:"foo" ~value:"bar");
  Storage.Engine.with_read_transaction environment (fun transaction ->
      let map =
        match Storage.Engine.open_map environment transaction ~name:"test" with
        | Some m -> m
        | None -> Alcotest.fail "expected map to exist"
      in
      Alcotest.(check (option string))
        "hello" (Some "world")
        (Storage.Engine.get map transaction ~key:"hello");
      Alcotest.(check (option string))
        "foo" (Some "bar")
        (Storage.Engine.get map transaction ~key:"foo");
      Alcotest.(check (option string))
        "missing key" None
        (Storage.Engine.get map transaction ~key:"nope"))

let test_open_map_returns_none_when_missing () =
  with_temp_directory @@ fun directory ->
  with_environment directory @@ fun environment ->
  Storage.Engine.with_read_transaction environment (fun transaction ->
      Alcotest.(check bool)
        "absent map" true
        (Storage.Engine.open_map environment transaction ~name:"never-created"
        = None))

(* Populate a fresh map with the three pairs used across the [with_iter_seq]
   tests, then run [body] with a read transaction and the map. *)
let with_streaming_fixture body =
  with_temp_directory @@ fun directory ->
  with_environment directory @@ fun environment ->
  Storage.Engine.with_write_transaction environment (fun transaction ->
      let map =
        Storage.Engine.create_map environment transaction ~name:"test"
      in
      List.iter
        (fun (key, value) -> Storage.Engine.put map transaction ~key ~value)
        [ ("c", "3"); ("a", "1"); ("b", "2") ]);
  Storage.Engine.with_read_transaction environment (fun transaction ->
      let map =
        Option.get
          (Storage.Engine.open_map environment transaction ~name:"test")
      in
      body transaction map)

let test_with_iter_seq_streams_in_key_order () =
  with_streaming_fixture @@ fun transaction map ->
  let pairs =
    Storage.Engine.with_iter_seq map transaction (fun sequence ->
        List.of_seq sequence)
  in
  Alcotest.(check (list (pair string string)))
    "pairs in ascending key order"
    [ ("a", "1"); ("b", "2"); ("c", "3") ]
    pairs

let test_with_iter_seq_is_one_shot () =
  with_streaming_fixture @@ fun transaction map ->
  Storage.Engine.with_iter_seq map transaction (fun sequence ->
      let first_pass = List.of_seq sequence in
      let second_pass = List.of_seq sequence in
      Alcotest.(check (list (pair string string)))
        "first pass drains the cursor"
        [ ("a", "1"); ("b", "2"); ("c", "3") ]
        first_pass;
      Alcotest.(check (list (pair string string)))
        "second pass yields nothing once exhausted" [] second_pass)

let test_with_iter_seq_partial_consumption_is_safe () =
  with_streaming_fixture @@ fun transaction map ->
  let first_pair =
    Storage.Engine.with_iter_seq map transaction (fun sequence ->
        match sequence () with
        | Seq.Nil -> Alcotest.fail "expected at least one pair"
        | Seq.Cons (pair, _rest) -> pair)
  in
  Alcotest.(check (pair string string))
    "first pair pulled before exit" ("a", "1") first_pair;
  (* Subsequent reads against the same transaction must still succeed --
     leaving the cursor partly consumed should not poison the transaction. *)
  let pairs_after =
    Storage.Engine.with_iter_seq map transaction (fun sequence ->
        List.of_seq sequence)
  in
  Alcotest.(check (list (pair string string)))
    "fresh cursor still streams every pair"
    [ ("a", "1"); ("b", "2"); ("c", "3") ]
    pairs_after

let test_with_iter_seq_yields_empty_for_empty_map () =
  with_temp_directory @@ fun directory ->
  with_environment directory @@ fun environment ->
  Storage.Engine.with_write_transaction environment (fun transaction ->
      let _ = Storage.Engine.create_map environment transaction ~name:"empty" in
      ());
  Storage.Engine.with_read_transaction environment (fun transaction ->
      let map =
        Option.get
          (Storage.Engine.open_map environment transaction ~name:"empty")
      in
      let pairs =
        Storage.Engine.with_iter_seq map transaction (fun sequence ->
            List.of_seq sequence)
      in
      Alcotest.(check (list (pair string string)))
        "empty map yields empty seq" [] pairs)

let test_delete_removes_key () =
  with_temp_directory @@ fun directory ->
  with_environment directory @@ fun environment ->
  Storage.Engine.with_write_transaction environment (fun transaction ->
      let map =
        Storage.Engine.create_map environment transaction ~name:"test"
      in
      Storage.Engine.put map transaction ~key:"hello" ~value:"world";
      Storage.Engine.delete map transaction ~key:"hello");
  Storage.Engine.with_read_transaction environment (fun transaction ->
      let map =
        Option.get
          (Storage.Engine.open_map environment transaction ~name:"test")
      in
      Alcotest.(check (option string))
        "deleted key returns None" None
        (Storage.Engine.get map transaction ~key:"hello"))

let test_delete_is_no_op_on_absent_key () =
  with_temp_directory @@ fun directory ->
  with_environment directory @@ fun environment ->
  Storage.Engine.with_write_transaction environment (fun transaction ->
      let map =
        Storage.Engine.create_map environment transaction ~name:"test"
      in
      Storage.Engine.put map transaction ~key:"kept" ~value:"value";
      (* The absent-key delete must not raise. *)
      Storage.Engine.delete map transaction ~key:"never-there";
      (* Sibling keys must remain untouched. *)
      Alcotest.(check (option string))
        "sibling key untouched" (Some "value")
        (Storage.Engine.get map transaction ~key:"kept"))

let test_drop_map_removes_subdb_and_contents () =
  with_temp_directory @@ fun directory ->
  with_environment directory @@ fun environment ->
  Storage.Engine.with_write_transaction environment (fun transaction ->
      let map =
        Storage.Engine.create_map environment transaction ~name:"doomed"
      in
      Storage.Engine.put map transaction ~key:"a" ~value:"1";
      Storage.Engine.drop_map environment transaction ~name:"doomed");
  Storage.Engine.with_read_transaction environment (fun transaction ->
      Alcotest.(check bool)
        "subDB no longer exists" true
        (Storage.Engine.open_map environment transaction ~name:"doomed" = None))

let test_drop_map_raises_on_missing_subdb () =
  with_temp_directory @@ fun directory ->
  with_environment directory @@ fun environment ->
  Alcotest.check_raises "missing subDB raises Invalid_argument"
    (Invalid_argument
       "Storage.Engine.drop_map: subDB \"never-there\" does not exist")
    (fun () ->
      Storage.Engine.with_write_transaction environment (fun transaction ->
          Storage.Engine.drop_map environment transaction ~name:"never-there"))

let test_exception_aborts_write_transaction () =
  with_temp_directory @@ fun directory ->
  with_environment directory @@ fun environment ->
  (* Write transaction body raises after a put -- the put must not persist. *)
  (try
     Storage.Engine.with_write_transaction environment (fun transaction ->
         let map =
           Storage.Engine.create_map environment transaction ~name:"test"
         in
         Storage.Engine.put map transaction ~key:"hello" ~value:"world";
         failwith "boom")
   with Failure _ -> ());
  Storage.Engine.with_read_transaction environment (fun transaction ->
      match Storage.Engine.open_map environment transaction ~name:"test" with
      | None ->
          (* The map was never committed -- the abort rolled it back. *)
          ()
      | Some map ->
          Alcotest.(check (option string))
            "no hello" None
            (Storage.Engine.get map transaction ~key:"hello"))

(* Run [body] against a fresh environment opened with [open_environment]'s
   size limits, so a test can run storage out of room. *)
let with_limited_environment ?map_size ?max_maps body =
  with_temp_directory @@ fun directory ->
  let environment =
    Storage.Engine.open_environment ?map_size ?max_maps directory
  in
  Fun.protect
    ~finally:(fun () -> Storage.Engine.close_environment environment)
    (fun () -> body environment)

let test_a_full_database_raises_failure () =
  with_limited_environment ~map_size:(64 * 4096) @@ fun environment ->
  let value = String.make 1024 'x' in
  Alcotest.check_raises "map full"
    (Failure "Storage.Engine: the database is full") (fun () ->
      Storage.Engine.with_write_transaction environment (fun transaction ->
          let map =
            Storage.Engine.create_map environment transaction ~name:"test"
          in
          for index = 1 to 1000 do
            Storage.Engine.put map transaction ~key:(string_of_int index) ~value
          done))

let test_too_many_sub_databases_raises_failure () =
  with_limited_environment ~max_maps:1 @@ fun environment ->
  match
    Storage.Engine.with_write_transaction environment (fun transaction ->
        ignore (Storage.Engine.create_map environment transaction ~name:"a");
        ignore (Storage.Engine.create_map environment transaction ~name:"b"))
  with
  | () -> Alcotest.fail "expected the second subDB to fail"
  | exception Failure message ->
      Alcotest.(check bool)
        "message names the engine" true
        (String.starts_with ~prefix:"Storage.Engine: " message)

let () =
  Alcotest.run "storage"
    [
      ( "storage errors",
        [
          Alcotest.test_case "a full database raises Failure" `Quick
            test_a_full_database_raises_failure;
          Alcotest.test_case "too many sub-databases raises Failure" `Quick
            test_too_many_sub_databases_raises_failure;
        ] );
      ( "round-trip",
        [
          Alcotest.test_case "put then get" `Quick test_round_trip;
          Alcotest.test_case "open_map returns None when map missing" `Quick
            test_open_map_returns_none_when_missing;
        ] );
      ( "delete",
        [
          Alcotest.test_case "delete removes a present key" `Quick
            test_delete_removes_key;
          Alcotest.test_case "delete on an absent key is a no-op" `Quick
            test_delete_is_no_op_on_absent_key;
        ] );
      ( "drop_map",
        [
          Alcotest.test_case "drop_map removes the subDB and its contents"
            `Quick test_drop_map_removes_subdb_and_contents;
          Alcotest.test_case "drop_map raises on a never-existed subDB" `Quick
            test_drop_map_raises_on_missing_subdb;
        ] );
      ( "with_iter_seq",
        [
          Alcotest.test_case "streams pairs in key order" `Quick
            test_with_iter_seq_streams_in_key_order;
          Alcotest.test_case "re-iterating an exhausted sequence yields nothing"
            `Quick test_with_iter_seq_is_one_shot;
          Alcotest.test_case "partial consumption leaves the transaction usable"
            `Quick test_with_iter_seq_partial_consumption_is_safe;
          Alcotest.test_case "empty map yields an empty sequence" `Quick
            test_with_iter_seq_yields_empty_for_empty_map;
        ] );
      ( "abort",
        [
          Alcotest.test_case "exception inside with_write_transaction aborts"
            `Quick test_exception_aborts_write_transaction;
        ] );
    ]
