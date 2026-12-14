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
      let decoded = Encoding.decode_int64_key encoded in
      Alcotest.(check int64)
        (Printf.sprintf "%Ld round-trips" original)
        original decoded)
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

let test_decode_int64_key_rejects_wrong_length () =
  Alcotest.check_raises "seven bytes"
    (Invalid_argument "Encoding.decode_int64_key: expected 8 bytes, got 7")
    (fun () -> ignore (Encoding.decode_int64_key "1234567"))

let uuid text = Option.get (Uuidm.of_string text)

let test_uuid_key_round_trips () =
  let original = uuid "0198c2f1-7a3b-7c1d-9e2f-4a5b6c7d8e9f" in
  Alcotest.(check bool)
    "round-trips" true
    (Encoding.decode_uuid_key (Encoding.encode_uuid_key original) = original)

let test_uuid_key_is_byte_comparable () =
  let encode text = Encoding.encode_uuid_key (uuid text) in
  Alcotest.(check bool)
    "encoded smaller < encoded larger" true
    (String.compare
       (encode "0198c2f1-7a3b-7c1d-9e2f-4a5b6c7d8e9f")
       (encode "f0000000-0000-7000-8000-000000000000")
    < 0)

let test_decode_uuid_key_rejects_wrong_length () =
  Alcotest.check_raises "eight bytes"
    (Invalid_argument "Encoding.decode_uuid_key: expected 16 bytes, got 8")
    (fun () -> ignore (Encoding.decode_uuid_key "12345678"))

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
          Alcotest.test_case "decoding rejects inputs of the wrong length"
            `Quick test_decode_int64_key_rejects_wrong_length;
        ] );
      ( "uuid key",
        [
          Alcotest.test_case "round-trips" `Quick test_uuid_key_round_trips;
          Alcotest.test_case "encoded order matches the UUIDs' order" `Quick
            test_uuid_key_is_byte_comparable;
          Alcotest.test_case "decoding rejects inputs of the wrong length"
            `Quick test_decode_uuid_key_rejects_wrong_length;
        ] );
      ( "non-key cells",
        [
          Alcotest.test_case "round-trips a mixed list" `Quick
            test_row_value_round_trip;
          Alcotest.test_case "round-trips an empty list" `Quick
            test_row_value_round_trip_empty;
        ] );
    ]
