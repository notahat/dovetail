(** Tests for [Parse]. *)

open Dovetail_surface_parsing

let error_testable : Parse.error Alcotest.testable =
  Alcotest.testable
    (fun formatter ({ message; offset } : Parse.error) ->
      Format.fprintf formatter "%S at %d" message offset)
    ( = )

let result_testable = Alcotest.(result string error_testable)
let a_then_b = Angstrom.(char 'a' *> (string "b" <|> fail "expected b"))

let test_returns_the_parsed_value () =
  Alcotest.check result_testable "parsed" (Ok "b") (Parse.run a_then_b "ab")

let test_reports_the_message_and_where_parsing_failed () =
  Alcotest.check result_testable "failed at the x"
    (Error { message = "expected b"; offset = 1 })
    (Parse.run a_then_b "ax")

let test_reports_the_input_length_when_input_ends_too_soon () =
  Alcotest.check result_testable "failed at the end"
    (Error { message = "expected b"; offset = 1 })
    (Parse.run a_then_b "a")

let test_reports_a_failure_before_reading_any_input () =
  Alcotest.check result_testable "failed at the start"
    (Error { message = "nothing"; offset = 0 })
    (Parse.run (Angstrom.fail "nothing") "")

let () =
  Alcotest.run "parse"
    [
      ( "run",
        [
          Alcotest.test_case "returns the parsed value" `Quick
            test_returns_the_parsed_value;
          Alcotest.test_case "reports the message and where parsing failed"
            `Quick test_reports_the_message_and_where_parsing_failed;
          Alcotest.test_case "reports the input length when input ends too soon"
            `Quick test_reports_the_input_length_when_input_ends_too_soon;
          Alcotest.test_case "reports a failure before reading any input" `Quick
            test_reports_a_failure_before_reading_any_input;
        ] );
    ]
