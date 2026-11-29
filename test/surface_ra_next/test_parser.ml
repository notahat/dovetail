(** Tests for [Parser]. *)

open Dovetail_surface_ra_next

let rec describe : Ast.t -> string = function
  | Name name -> "Name " ^ name
  | Call { name; arguments } ->
      Printf.sprintf "Call %s(%s)" name
        (String.concat ", " (List.map describe_argument arguments))

and describe_argument (argument : Ast.argument) =
  match argument.label with
  | None -> describe argument.value
  | Some label -> label ^ ": " ^ describe argument.value

let ast_testable : Ast.t Alcotest.testable =
  Alcotest.testable (Fmt.of_to_string describe) ( = )

let check_parses_to label expected input =
  match Parser.parse input with
  | Ok ast -> Alcotest.check ast_testable label expected ast
  | Error message ->
      Alcotest.failf "%s: expected Ok, got Error %S" label message

let check_rejects label input =
  match Parser.parse input with
  | Ok _ -> Alcotest.failf "%s: expected a parse error for %S" label input
  | Error _ -> ()

let positional value : Ast.argument = { label = None; value }
let named label value : Ast.argument = { label = Some label; value }
let test_parses_a_bare_name () = check_parses_to "users" (Name "users") "users"

let test_accepts_digits_and_underscores_after_the_first_letter () =
  check_parses_to "order_items2" (Name "order_items2") "order_items2"

let test_ignores_surrounding_whitespace () =
  check_parses_to "padded" (Name "users") "  users \n"

let test_rejects_empty_input () = check_rejects "empty" ""

let test_rejects_a_name_starting_with_a_digit () =
  check_rejects "leading digit" "1users"

let test_rejects_trailing_input () = check_rejects "trailing" "users;"

let test_parses_a_call_with_positional_arguments () =
  check_parses_to "cross"
    (Call
       {
         name = "cross";
         arguments = [ positional (Name "users"); positional (Name "orders") ];
       })
    "cross(users, orders)"

let test_ignores_whitespace_inside_the_parentheses () =
  check_parses_to "spaced"
    (Call
       {
         name = "cross";
         arguments = [ positional (Name "users"); positional (Name "orders") ];
       })
    "cross( users ,orders )"

let test_parses_a_named_argument () =
  check_parses_to "named"
    (Call
       {
         name = "join";
         arguments =
           [
             positional (Name "users");
             positional (Name "orders");
             named "on" (Name "matches");
           ];
       })
    "join(users, orders, on: matches)"

let test_parses_a_call_with_no_arguments () =
  check_parses_to "no arguments"
    (Call { name = "tables"; arguments = [] })
    "tables()"

let test_parses_a_call_inside_an_argument () =
  check_parses_to "nested"
    (Call
       {
         name = "cross";
         arguments =
           [
             positional
               (Call
                  {
                    name = "cross";
                    arguments =
                      [ positional (Name "users"); positional (Name "orders") ];
                  });
             positional (Name "users");
           ];
       })
    "cross(cross(users, orders), users)"

let test_rejects_a_space_before_the_parenthesis () =
  check_rejects "space before paren" "cross (users, orders)"

let test_rejects_a_missing_closing_parenthesis () =
  check_rejects "unclosed" "cross(users, orders"

let test_rejects_a_trailing_comma () =
  check_rejects "trailing comma" "cross(users, orders,)"

let test_rejects_a_space_before_a_label_colon () =
  check_rejects "space before colon" "join(users, orders, on : matches)"

let cross left right : Ast.t =
  Call { name = "cross"; arguments = [ positional left; positional right ] }

let test_passes_the_piped_value_as_the_first_argument () =
  check_parses_to "pipe"
    (cross (Name "users") (Name "orders"))
    "users | cross(orders)"

let test_puts_the_piped_value_before_named_arguments () =
  check_parses_to "pipe with label"
    (Call
       {
         name = "join";
         arguments =
           [
             positional (Name "users");
             positional (Name "orders");
             named "on" (Name "matches");
           ];
       })
    "users | join(orders, on: matches)"

let test_pipes_into_a_call_with_no_other_arguments () =
  check_parses_to "pipe into empty call"
    (Call { name = "type"; arguments = [ positional (Name "users") ] })
    "users | type()"

let test_chains_stages_left_to_right () =
  check_parses_to "chain"
    (cross (cross (Name "users") (Name "orders")) (Name "items"))
    "users | cross(orders) | cross(items)"

let test_needs_no_whitespace_around_the_pipe () =
  check_parses_to "tight pipe"
    (cross (Name "users") (Name "orders"))
    "users|cross(orders)"

let test_allows_a_pipeline_inside_an_argument () =
  check_parses_to "pipeline argument"
    (cross (cross (Name "users") (Name "orders")) (Name "items"))
    "cross(users | cross(orders), items)"

let test_rejects_a_pipe_with_nothing_after_it () =
  check_rejects "dangling pipe" "users |"

let test_rejects_a_pipe_with_nothing_before_it () =
  check_rejects "leading pipe" "| cross(orders)"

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
      ( "calls",
        [
          Alcotest.test_case "parses a call with positional arguments" `Quick
            test_parses_a_call_with_positional_arguments;
          Alcotest.test_case "ignores whitespace inside the parentheses" `Quick
            test_ignores_whitespace_inside_the_parentheses;
          Alcotest.test_case "parses a named argument" `Quick
            test_parses_a_named_argument;
          Alcotest.test_case "parses a call with no arguments" `Quick
            test_parses_a_call_with_no_arguments;
          Alcotest.test_case "parses a call inside an argument" `Quick
            test_parses_a_call_inside_an_argument;
          Alcotest.test_case "rejects a space before the parenthesis" `Quick
            test_rejects_a_space_before_the_parenthesis;
          Alcotest.test_case "rejects a missing closing parenthesis" `Quick
            test_rejects_a_missing_closing_parenthesis;
          Alcotest.test_case "rejects a trailing comma" `Quick
            test_rejects_a_trailing_comma;
          Alcotest.test_case "rejects a space before a label's colon" `Quick
            test_rejects_a_space_before_a_label_colon;
        ] );
      ( "pipes",
        [
          Alcotest.test_case "passes the piped value as the first argument"
            `Quick test_passes_the_piped_value_as_the_first_argument;
          Alcotest.test_case "puts the piped value before named arguments"
            `Quick test_puts_the_piped_value_before_named_arguments;
          Alcotest.test_case "pipes into a call with no other arguments" `Quick
            test_pipes_into_a_call_with_no_other_arguments;
          Alcotest.test_case "chains stages left to right" `Quick
            test_chains_stages_left_to_right;
          Alcotest.test_case "needs no whitespace around the pipe" `Quick
            test_needs_no_whitespace_around_the_pipe;
          Alcotest.test_case "allows a pipeline inside an argument" `Quick
            test_allows_a_pipeline_inside_an_argument;
          Alcotest.test_case "rejects a pipe with nothing after it" `Quick
            test_rejects_a_pipe_with_nothing_after_it;
          Alcotest.test_case "rejects a pipe with nothing before it" `Quick
            test_rejects_a_pipe_with_nothing_before_it;
        ] );
    ]
