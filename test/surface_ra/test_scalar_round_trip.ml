(** Round-trip tests for scalar values: for each [Scalar.value] in a hand-rolled
    corpus, parsing what [Printer.format] prints yields an [Ast.Literal] holding
    the same value. *)

open Dovetail_surface_ra
open Dovetail_core

(* Polymorphic equality is safe for [Scalar.value], a plain algebraic data
   type. *)
let scalar_testable =
  Alcotest.testable
    (fun formatter value ->
      Format.fprintf formatter "%s" (Scalar.to_string value))
    ( = )

(* Print [value] as the REPL would, parse the text back, and assert the
   parser produced a literal holding the same value. *)
let check_round_trip (value : Scalar.value) =
  let printed =
    Format.asprintf "%a" Printer.format
      (Term.Scalar_value value : [ `Bag ] Term.t)
  in
  match Parser.parse printed with
  | Ok (Ast.Literal parsed_value) ->
      Alcotest.check scalar_testable
        (Printf.sprintf "round trip of %S" printed)
        value parsed_value
  | Ok _ -> Alcotest.failf "%S parsed to something other than a literal" printed
  | Error { message; _ } ->
      Alcotest.failf "%S failed to parse: %s" printed message

let test_round_trip_int64_positive () = check_round_trip (Scalar.Int64 42L)
let test_round_trip_int64_negative () = check_round_trip (Scalar.Int64 (-7L))
let test_round_trip_int64_zero () = check_round_trip (Scalar.Int64 0L)
let test_round_trip_int64_max () = check_round_trip (Scalar.Int64 Int64.max_int)
let test_round_trip_int64_min () = check_round_trip (Scalar.Int64 Int64.min_int)
let test_round_trip_string_simple () = check_round_trip (Scalar.String "Alice")
let test_round_trip_string_empty () = check_round_trip (Scalar.String "")

let test_round_trip_string_with_spaces () =
  check_round_trip (Scalar.String "hello world")

let test_round_trip_string_with_quote_and_backslash () =
  check_round_trip (Scalar.String "say \"hi\" \\ bye")

let test_round_trip_bool_true () = check_round_trip (Scalar.Bool true)
let test_round_trip_bool_false () = check_round_trip (Scalar.Bool false)

let test_round_trip_uuid () =
  check_round_trip
    (Scalar.Uuid
       (Option.get (Uuidm.of_string "0198c2f1-7a3b-7c1d-9e2f-4a5b6c7d8e9f")))

let () =
  Alcotest.run "scalar_round_trip"
    [
      ( "int64",
        [
          Alcotest.test_case "positive" `Quick test_round_trip_int64_positive;
          Alcotest.test_case "negative" `Quick test_round_trip_int64_negative;
          Alcotest.test_case "zero" `Quick test_round_trip_int64_zero;
          Alcotest.test_case "Int64.max_int" `Quick test_round_trip_int64_max;
          Alcotest.test_case "Int64.min_int" `Quick test_round_trip_int64_min;
        ] );
      ( "string",
        [
          Alcotest.test_case "simple ASCII" `Quick test_round_trip_string_simple;
          Alcotest.test_case "empty" `Quick test_round_trip_string_empty;
          Alcotest.test_case "with spaces" `Quick
            test_round_trip_string_with_spaces;
          Alcotest.test_case "with a quote and a backslash" `Quick
            test_round_trip_string_with_quote_and_backslash;
        ] );
      ( "bool",
        [
          Alcotest.test_case "true" `Quick test_round_trip_bool_true;
          Alcotest.test_case "false" `Quick test_round_trip_bool_false;
        ] );
      ("uuid", [ Alcotest.test_case "any" `Quick test_round_trip_uuid ]);
    ]
