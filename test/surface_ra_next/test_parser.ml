(** Tests for [Parser]. *)

open Dovetail_surface_ra_next

let ast_testable : Ast.t Alcotest.testable =
  Alcotest.testable
    (Fmt.of_to_string (function Ast.Name name -> "Name " ^ name))
    ( = )

let check_parses_to label expected input =
  match Parser.parse input with
  | Ok ast -> Alcotest.check ast_testable label expected ast
  | Error message ->
      Alcotest.failf "%s: expected Ok, got Error %S" label message

let check_rejects label input =
  match Parser.parse input with
  | Ok _ -> Alcotest.failf "%s: expected a parse error for %S" label input
  | Error _ -> ()

let test_parses_a_bare_name () = check_parses_to "users" (Name "users") "users"

let test_accepts_digits_and_underscores_after_the_first_letter () =
  check_parses_to "order_items2" (Name "order_items2") "order_items2"

let test_ignores_surrounding_whitespace () =
  check_parses_to "padded" (Name "users") "  users \n"

let test_rejects_empty_input () = check_rejects "empty" ""

let test_rejects_a_name_starting_with_a_digit () =
  check_rejects "leading digit" "1users"

let test_rejects_trailing_input () = check_rejects "trailing" "users;"

let () =
  Alcotest.run "ra_next_parser"
    [
      ( "names",
        [
          Alcotest.test_case "parses a bare name" `Quick test_parses_a_bare_name;
          Alcotest.test_case
            "accepts digits and underscores after the first letter" `Quick
            test_accepts_digits_and_underscores_after_the_first_letter;
          Alcotest.test_case "ignores surrounding whitespace" `Quick
            test_ignores_surrounding_whitespace;
          Alcotest.test_case "rejects empty input" `Quick
            test_rejects_empty_input;
          Alcotest.test_case "rejects a name starting with a digit" `Quick
            test_rejects_a_name_starting_with_a_digit;
          Alcotest.test_case "rejects trailing input" `Quick
            test_rejects_trailing_input;
        ] );
    ]
