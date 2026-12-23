(** Tests for [Encoding]. *)

open Dovetail_core
open Dovetail_storage

let test_int64_key_round_trip () =
  let inputs =
    [ Int64.min_int; -1L; 0L; 1L; Int64.max_int; 42L; -42L; 1234567890L ]
  in
  List.iter
    (fun original ->
      let encoded = Encoding.encode_int64_key original in
      let decoded = Encoding.decode_int64_key encoded ~position:0 in
      Alcotest.(check (pair int64 int))
        (Printf.sprintf "%Ld round-trips" original)
        (original, 8) decoded)
    inputs

let test_int64_key_is_byte_comparable () =
  let pairs =
    [
      (Int64.min_int, Int64.max_int);
      (-1000L, -1L);
      (-1L, 0L);
      (0L, 1L);
      (1L, 1000L);
      (-100L, 100L);
    ]
  in
  List.iter
    (fun (smaller, larger) ->
      let encoded_smaller = Encoding.encode_int64_key smaller in
      let encoded_larger = Encoding.encode_int64_key larger in
      Alcotest.(check bool)
        (Printf.sprintf "encoded %Ld < encoded %Ld" smaller larger)
        true
        (String.compare encoded_smaller encoded_larger < 0))
    pairs

let test_int64_key_is_eight_bytes () =
  Alcotest.(check int)
    "eight bytes" 8
    (String.length (Encoding.encode_int64_key 0L))

let test_decode_int64_key_rejects_too_few_bytes () =
  Alcotest.check_raises "seven bytes"
    (Invalid_argument "Encoding.decode_int64_key: malformed key") (fun () ->
      ignore (Encoding.decode_int64_key "12345678" ~position:1))

let uuid text = Option.get (Uuidm.of_string text)

let test_uuid_key_round_trips () =
  let original = uuid "0198c2f1-7a3b-7c1d-9e2f-4a5b6c7d8e9f" in
  Alcotest.(check bool)
    "round-trips" true
    (Encoding.decode_uuid_key (Encoding.encode_uuid_key original) ~position:0
    = (original, 16))

let test_uuid_key_is_byte_comparable () =
  let encode text = Encoding.encode_uuid_key (uuid text) in
  Alcotest.(check bool)
    "encoded smaller < encoded larger" true
    (String.compare
       (encode "0198c2f1-7a3b-7c1d-9e2f-4a5b6c7d8e9f")
       (encode "f0000000-0000-7000-8000-000000000000")
    < 0)

let test_decode_uuid_key_rejects_too_few_bytes () =
  Alcotest.check_raises "eight bytes"
    (Invalid_argument "Encoding.decode_uuid_key: malformed key") (fun () ->
      ignore (Encoding.decode_uuid_key "12345678" ~position:0))

(* Strings whose encodings could go wrong: empty, starting one another,
   holding the bytes the encoding uses itself, and beyond ASCII. *)
let awkward_strings =
  [
    "";
    "a";
    "ab";
    "b";
    "Z";
    "\x00";
    "\x00\x00";
    "\x00\xff";
    "\x01";
    "a\x00";
    "a\x00b";
    "a\x00\xff";
    "a\x01";
    "\xff";
    "éclair";
  ]

let test_string_key_round_trips () =
  List.iter
    (fun original ->
      let encoded = Encoding.encode_string_key original in
      Alcotest.(check (pair string int))
        (Printf.sprintf "%S round-trips" original)
        (original, String.length encoded)
        (Encoding.decode_string_key encoded ~position:0))
    awkward_strings

let test_string_key_is_byte_comparable () =
  let sign_of_comparison left right =
    Int.compare (String.compare left right) 0
  in
  List.iter
    (fun left ->
      List.iter
        (fun right ->
          Alcotest.(check int)
            (Printf.sprintf "%S against %S" left right)
            (sign_of_comparison left right)
            (sign_of_comparison
               (Encoding.encode_string_key left)
               (Encoding.encode_string_key right)))
        awkward_strings)
    awkward_strings

let test_string_key_ends_with_a_terminator () =
  Alcotest.(check string)
    "a plain string" "nz\x00\x00"
    (Encoding.encode_string_key "nz");
  Alcotest.(check string)
    "an empty string" "\x00\x00"
    (Encoding.encode_string_key "")

let test_decode_string_key_rejects_malformed_bytes () =
  let check_rejects description bytes =
    Alcotest.check_raises description
      (Invalid_argument "Encoding.decode_string_key: malformed key") (fun () ->
        ignore (Encoding.decode_string_key bytes ~position:0))
  in
  check_rejects "no terminator" "nz";
  check_rejects "half a terminator" "nz\x00";
  check_rejects "an unknown escape" "n\x00z\x00\x00"

let test_bool_key_round_trips () =
  List.iter
    (fun original ->
      Alcotest.(check (pair bool int))
        (Printf.sprintf "%b round-trips" original)
        (original, 1)
        (Encoding.decode_bool_key
           (Encoding.encode_bool_key original)
           ~position:0))
    [ false; true ]

let test_bool_key_sorts_false_first () =
  Alcotest.(check bool)
    "encoded false < encoded true" true
    (String.compare
       (Encoding.encode_bool_key false)
       (Encoding.encode_bool_key true)
    < 0)

let test_decode_bool_key_rejects_malformed_bytes () =
  let check_rejects description bytes =
    Alcotest.check_raises description
      (Invalid_argument "Encoding.decode_bool_key: malformed key") (fun () ->
        ignore (Encoding.decode_bool_key bytes ~position:0))
  in
  check_rejects "neither 0 nor 1" "\x02";
  check_rejects "no bytes" ""

let test_row_value_round_trip () =
  let values : Scalar.value list =
    [ Int64 42L; String "hello"; Bool true; Int64 (-1L); Bool false ]
  in
  let encoded = Encoding.encode_non_key_cells values in
  let decoded = Encoding.decode_non_key_cells encoded in
  Alcotest.(check bool) "decoded equals original" true (decoded = values)

let test_row_value_round_trip_empty () =
  let encoded = Encoding.encode_non_key_cells [] in
  let decoded = Encoding.decode_non_key_cells encoded in
  Alcotest.(check bool) "empty list round-trips" true (decoded = [])

let () =
  Alcotest.run "encoding"
    [
      ( "int64 key",
        [
          Alcotest.test_case "round-trips a range of values" `Quick
            test_int64_key_round_trip;
          Alcotest.test_case "encoded order matches numeric order" `Quick
            test_int64_key_is_byte_comparable;
          Alcotest.test_case "encoding is exactly eight bytes" `Quick
            test_int64_key_is_eight_bytes;
          Alcotest.test_case "decoding rejects too few bytes" `Quick
            test_decode_int64_key_rejects_too_few_bytes;
        ] );
      ( "uuid key",
        [
          Alcotest.test_case "round-trips" `Quick test_uuid_key_round_trips;
          Alcotest.test_case "encoded order matches the UUIDs' order" `Quick
            test_uuid_key_is_byte_comparable;
          Alcotest.test_case "decoding rejects too few bytes" `Quick
            test_decode_uuid_key_rejects_too_few_bytes;
        ] );
      ( "string key",
        [
          Alcotest.test_case "round-trips" `Quick test_string_key_round_trips;
          Alcotest.test_case "encoded order matches the strings' order" `Quick
            test_string_key_is_byte_comparable;
          Alcotest.test_case "ends with a terminator" `Quick
            test_string_key_ends_with_a_terminator;
          Alcotest.test_case "decoding rejects malformed bytes" `Quick
            test_decode_string_key_rejects_malformed_bytes;
        ] );
      ( "bool key",
        [
          Alcotest.test_case "round-trips" `Quick test_bool_key_round_trips;
          Alcotest.test_case "false sorts before true" `Quick
            test_bool_key_sorts_false_first;
          Alcotest.test_case "decoding rejects malformed bytes" `Quick
            test_decode_bool_key_rejects_malformed_bytes;
        ] );
      ( "non-key cells",
        [
          Alcotest.test_case "round-trips a mixed list" `Quick
            test_row_value_round_trip;
          Alcotest.test_case "round-trips an empty list" `Quick
            test_row_value_round_trip_empty;
        ] );
    ]
