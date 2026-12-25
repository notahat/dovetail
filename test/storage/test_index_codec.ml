(** Tests for [Index_codec]. *)

open Dovetail_storage
open Dovetail_core

let encode_id id = Encoding.encode_int64_key (Int64.of_int id)

(* The positions in [row_values] that an index on them finds for [value]. Each
   row's position is its key. *)
let find_rows kind row_values value =
  let ({ start; stop } : Row_codec.byte_range) =
    Index_codec.encode_range kind value
  in
  let is_in_range entry_bytes =
    entry_bytes >= start
    && match stop with None -> true | Some stop -> entry_bytes < stop
  in
  List.mapi
    (fun id row_value ->
      (id, Index_codec.encode_entry kind row_value ~key_bytes:(encode_id id)))
    row_values
  |> List.filter_map (fun (id, (entry_bytes, _key_bytes)) ->
      if is_in_range entry_bytes then Some id else None)

(* Checks that looking for each of [values] finds only the row that has it. *)
let check_found_alone kind values =
  List.iteri
    (fun id value ->
      Alcotest.(check (list int))
        (Printf.sprintf "rows found for value %d" id)
        [ id ]
        (find_rows kind values value))
    values

let uuid text = Scalar.Uuid (Option.get (Uuidm.of_string text))

let test_finds_int64s () =
  check_found_alone Int64
    [
      Int64 Int64.min_int; Int64 (-1L); Int64 0L; Int64 1L; Int64 Int64.max_int;
    ]

let test_finds_strings () =
  check_found_alone String
    [ String ""; String "a"; String "ab"; String "a\x00"; String "b" ]

let test_finds_bools () = check_found_alone Bool [ Bool false; Bool true ]

let test_finds_uuids () =
  check_found_alone Uuid
    [
      uuid "00000000-0000-0000-0000-000000000000";
      uuid "0198c2f1-7a3b-7c1d-9e2f-4a5b6c7d8e9f";
      uuid "ffffffff-ffff-ffff-ffff-ffffffffffff";
    ]

let test_finds_every_row_with_a_value () =
  Alcotest.(check (list int))
    "rows found" [ 0; 2 ]
    (find_rows Int64 [ Int64 7L; Int64 8L; Int64 7L ] (Int64 7L))

let test_finds_missing_values () =
  let row_values = [ Scalar.None; String ""; String "555"; None ] in
  Alcotest.(check (list int))
    "rows with no value" [ 0; 3 ]
    (find_rows (Optional String) row_values None);
  Alcotest.(check (list int))
    "rows with a value" [ 2 ]
    (find_rows (Optional String) row_values (String "555"))

let test_rejects_a_missing_value_for_a_required_attribute () =
  match Index_codec.encode_range String None with
  | _ -> Alcotest.fail "expected Invalid_argument"
  | exception Invalid_argument _ -> ()

let test_tells_apart_values_of_any_length () =
  check_found_alone String
    (List.init 600 (fun length -> Scalar.String (String.make length 'a')))

let test_tells_apart_long_values_that_start_the_same () =
  let start = String.make 1000 'a' in
  check_found_alone String [ String (start ^ "b"); String (start ^ "c") ]

let test_every_entry_is_short_enough_to_store () =
  List.iter
    (fun value_length ->
      let entry_bytes, _key_bytes =
        Index_codec.encode_entry (Optional String)
          (String (String.make value_length 'a'))
          ~key_bytes:(String.make Engine.max_key_length 'k')
      in
      Alcotest.(check bool)
        (Printf.sprintf "a value of %d bytes" value_length)
        true
        (String.length entry_bytes <= Engine.max_key_length))
    [ 0; 100; 250; 251; 252; 253; 254; 255; 256; 511; 10_000 ]

let test_tells_apart_rows_whose_long_keys_start_the_same () =
  let start = String.make (Engine.max_key_length - 1) 'k' in
  let encode_with_key key_bytes =
    fst (Index_codec.encode_entry Int64 (Int64 7L) ~key_bytes)
  in
  Alcotest.(check bool)
    "entries differ" true
    (encode_with_key (start ^ "1") <> encode_with_key (start ^ "2"))

let test_holds_the_whole_of_a_long_key () =
  let key_bytes = String.make Engine.max_key_length 'k' in
  Alcotest.(check string)
    "key bytes" key_bytes
    (snd (Index_codec.encode_entry Int64 (Int64 7L) ~key_bytes))

let test_orders_entries_by_value_and_then_key () =
  let entries =
    List.map
      (fun (value, id) ->
        fst
          (Index_codec.encode_entry (Optional String) value
             ~key_bytes:(encode_id id)))
      [
        (None, 9);
        (String "", 8);
        (String "a", 1);
        (String "a", 2);
        (String "ab", 0);
        (String "b", 0);
      ]
  in
  Alcotest.(check (list string))
    "already sorted"
    (List.sort String.compare entries)
    entries

let () =
  Alcotest.run "index_codec"
    [
      ( "finding a value",
        [
          Alcotest.test_case "finds int64s" `Quick test_finds_int64s;
          Alcotest.test_case "finds strings" `Quick test_finds_strings;
          Alcotest.test_case "finds bools" `Quick test_finds_bools;
          Alcotest.test_case "finds uuids" `Quick test_finds_uuids;
          Alcotest.test_case "finds every row with a value" `Quick
            test_finds_every_row_with_a_value;
          Alcotest.test_case "finds missing values" `Quick
            test_finds_missing_values;
          Alcotest.test_case "rejects a missing value for a required attribute"
            `Quick test_rejects_a_missing_value_for_a_required_attribute;
        ] );
      ( "long values and keys",
        [
          Alcotest.test_case "tells apart values of any length" `Quick
            test_tells_apart_values_of_any_length;
          Alcotest.test_case "tells apart long values that start the same"
            `Quick test_tells_apart_long_values_that_start_the_same;
          Alcotest.test_case "every entry is short enough to store" `Quick
            test_every_entry_is_short_enough_to_store;
          Alcotest.test_case "tells apart rows whose long keys start the same"
            `Quick test_tells_apart_rows_whose_long_keys_start_the_same;
          Alcotest.test_case "holds the whole of a long key" `Quick
            test_holds_the_whole_of_a_long_key;
        ] );
      ( "order",
        [
          Alcotest.test_case "orders entries by value and then key" `Quick
            test_orders_entries_by_value_and_then_key;
        ] );
    ]
