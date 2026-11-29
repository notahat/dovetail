(** Tests for [Multi_line]: deciding whether a query typed so far needs more
    lines. *)

open Dovetail_frontend

let check_unfinished label input =
  Alcotest.(check bool) label true (Multi_line.is_unfinished input)

let check_finished label input =
  Alcotest.(check bool) label false (Multi_line.is_unfinished input)

let test_a_complete_query_is_finished () =
  check_finished "table" "users | restrict id = 1"

let test_empty_input_is_finished () = check_finished "empty" ""

let test_an_unclosed_bracket_is_unfinished () =
  check_unfinished "parenthesis" "users | restrict (id = 1";
  check_unfinished "square bracket" "[{id: 1},";
  check_unfinished "brace" "{id key, name}[(1, \"a\")] | insert into: {"

let test_closed_brackets_are_finished () =
  check_finished "all closed" "cross(users, [{id: 1}])"

let test_more_closing_than_opening_brackets_is_finished () =
  check_finished "extra closing" "users)"

let test_brackets_inside_strings_are_ignored () =
  check_finished "open in string" "users | restrict name = \"(\"";
  check_unfinished "close in string" "users | restrict (name = \")\""

let test_an_escaped_quote_doesnt_end_a_string () =
  check_finished "escaped quote" "users | restrict name = \"\\\"(\""

let test_a_trailing_pipe_is_unfinished () =
  check_unfinished "pipe" "users |";
  check_unfinished "pipe then blanks" "users |  \t"

let test_a_trailing_comma_is_unfinished () =
  check_unfinished "comma" "users | project id,"

let test_a_pipe_inside_a_string_is_finished () =
  check_finished "pipe in string" "users | restrict name = \"a |\""

let test_a_query_completed_on_a_later_line_is_finished () =
  check_finished "pipe then stage" "users |\nproject id";
  check_finished "bracket closed" "cross(users,\norders)"

let () =
  Alcotest.run "multi_line"
    [
      ( "is_unfinished",
        [
          Alcotest.test_case "a complete query is finished" `Quick
            test_a_complete_query_is_finished;
          Alcotest.test_case "empty input is finished" `Quick
            test_empty_input_is_finished;
          Alcotest.test_case "an unclosed bracket is unfinished" `Quick
            test_an_unclosed_bracket_is_unfinished;
          Alcotest.test_case "closed brackets are finished" `Quick
            test_closed_brackets_are_finished;
          Alcotest.test_case "more closing than opening brackets is finished"
            `Quick test_more_closing_than_opening_brackets_is_finished;
          Alcotest.test_case "brackets inside strings are ignored" `Quick
            test_brackets_inside_strings_are_ignored;
          Alcotest.test_case "an escaped quote doesn't end a string" `Quick
            test_an_escaped_quote_doesnt_end_a_string;
          Alcotest.test_case "a trailing pipe is unfinished" `Quick
            test_a_trailing_pipe_is_unfinished;
          Alcotest.test_case "a trailing comma is unfinished" `Quick
            test_a_trailing_comma_is_unfinished;
          Alcotest.test_case "a pipe inside a string is finished" `Quick
            test_a_pipe_inside_a_string_is_finished;
          Alcotest.test_case "a query completed on a later line is finished"
            `Quick test_a_query_completed_on_a_later_line_is_finished;
        ] );
    ]
