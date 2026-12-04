(** Tests for [Subquery_values], which answers an [in] while running its
    subquery at most twice. *)

open Dovetail_execution
open Dovetail_core

(* A stand-in subquery yielding [values], with counts of how many times it
   has run and how many values have been read from it. *)
type counted_subquery = {
  run : (Scalar.value Seq.t -> bool) -> bool;
  run_count : int ref;
  read_count : int ref;
}

let counted_subquery values =
  let run_count = ref 0 in
  let read_count = ref 0 in
  let run read =
    incr run_count;
    read
      (Seq.map
         (fun value ->
           incr read_count;
           value)
         (List.to_seq values))
  in
  { run; run_count; read_count }

let int value = Scalar.Int64 (Int64.of_int value)
let one_two_three = [ int 1; int 2; int 3 ]

(* Ask whether each of [sought] is among [subquery]'s values, through one
   [Subquery_values.t], giving the answers. *)
let ask subquery sought =
  let values = Subquery_values.create () in
  List.map (Subquery_values.contains values ~run:subquery.run) sought

let check_counts ~runs ~reads subquery =
  Alcotest.(check (pair int int))
    "runs and values read" (runs, reads)
    (!(subquery.run_count), !(subquery.read_count))

let test_a_first_match_stops_early () =
  let subquery = counted_subquery one_two_three in
  Alcotest.(check (list bool)) "found" [ true ] (ask subquery [ int 1 ]);
  check_counts ~runs:1 ~reads:1 subquery

let test_a_repeated_value_doesnt_run_the_subquery_again () =
  let subquery = counted_subquery one_two_three in
  Alcotest.(check (list bool))
    "found twice" [ true; true ]
    (ask subquery [ int 1; int 1 ]);
  check_counts ~runs:1 ~reads:1 subquery

let test_a_first_value_with_no_match_reads_every_value_in_one_run () =
  let subquery = counted_subquery one_two_three in
  Alcotest.(check (list bool))
    "missing, then found, then missing" [ false; true; false ]
    (ask subquery [ int 9; int 2; int 8 ]);
  check_counts ~runs:1 ~reads:3 subquery

let test_a_second_run_reads_every_value () =
  let subquery = counted_subquery one_two_three in
  Alcotest.(check (list bool))
    "found, found, missing" [ true; true; false ]
    (ask subquery [ int 1; int 3; int 9 ]);
  check_counts ~runs:2 ~reads:4 subquery

let test_there_are_no_runs_after_the_second () =
  let subquery = counted_subquery one_two_three in
  Alcotest.(check (list bool))
    "found, missing, missing, found"
    [ true; false; false; true ]
    (ask subquery [ int 1; int 9; int 8; int 2 ]);
  check_counts ~runs:2 ~reads:4 subquery

let test_an_empty_subquery_runs_once () =
  let subquery = counted_subquery [] in
  Alcotest.(check (list bool))
    "missing twice" [ false; false ]
    (ask subquery [ int 1; int 2 ]);
  check_counts ~runs:1 ~reads:0 subquery

let test_strings_are_compared_by_value () =
  let subquery =
    counted_subquery [ Scalar.String "Alice"; Scalar.String "Bob" ]
  in
  Alcotest.(check (list bool))
    "Bob found, Carol missing" [ true; false ]
    (ask subquery [ Scalar.String "Bob"; Scalar.String "Carol" ])

let test_booleans_are_compared_by_value () =
  let subquery = counted_subquery [ Scalar.Bool true ] in
  Alcotest.(check (list bool))
    "true found, false missing" [ true; false ]
    (ask subquery [ Scalar.Bool true; Scalar.Bool false ])

let () =
  Alcotest.run "subquery_values"
    [
      ( "contains",
        [
          Alcotest.test_case "a first match stops early" `Quick
            test_a_first_match_stops_early;
          Alcotest.test_case "a repeated value doesn't run the subquery again"
            `Quick test_a_repeated_value_doesnt_run_the_subquery_again;
          Alcotest.test_case
            "a first value with no match reads every value in one run" `Quick
            test_a_first_value_with_no_match_reads_every_value_in_one_run;
          Alcotest.test_case "a second run reads every value" `Quick
            test_a_second_run_reads_every_value;
          Alcotest.test_case "there are no runs after the second" `Quick
            test_there_are_no_runs_after_the_second;
          Alcotest.test_case "an empty subquery runs once" `Quick
            test_an_empty_subquery_runs_once;
          Alcotest.test_case "strings are compared by value" `Quick
            test_strings_are_compared_by_value;
          Alcotest.test_case "booleans are compared by value" `Quick
            test_booleans_are_compared_by_value;
        ] );
    ]
