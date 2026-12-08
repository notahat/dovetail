(** Tests for [Lexical]. *)

open Dovetail_surface_parsing

let parses label parser input expected_value testable =
  match Parse.run parser input with
  | Ok actual_value -> Alcotest.check testable label expected_value actual_value
  | Error { message; _ } ->
      Alcotest.failf "%s: expected %S to parse but got: %s" label input message

let rejects label parser input ~message:expected_message ~offset:expected_offset
    =
  match Parse.run parser input with
  | Ok _ -> Alcotest.failf "%s: expected %S to be rejected" label input
  | Error { message; offset } ->
      Alcotest.(check (pair string int))
        label
        (expected_message, expected_offset)
        (message, offset)

let test_reads_a_positive_integer () =
  parses "integer" Lexical.integer "42" 42L Alcotest.int64

let test_reads_a_negative_integer () =
  parses "integer" Lexical.integer "-42" (-42L) Alcotest.int64

let test_rejects_a_minus_with_no_digits () =
  rejects "minus" Lexical.integer "-x" ~message:"expected a digit" ~offset:1

let test_rejects_an_integer_out_of_range () =
  rejects "range" Lexical.integer "9223372036854775808"
    ~message:"integer out of range" ~offset:19

let test_skips_every_kind_of_whitespace () =
  parses "whitespace"
    Angstrom.(Lexical.whitespace *> char 'a')
    " \t\r\n a" 'a' Alcotest.char

let test_expect_names_the_missing_character () =
  rejects "expect" (Lexical.expect ')') "x" ~message:"expected ')'" ~offset:0

let test_a_word_continues_with_letters_digits_and_underscores () =
  Alcotest.(check (list bool))
    "continuations"
    [ true; true; true; false; false ]
    (List.map Lexical.is_word_continuation [ 'a'; '7'; '_'; '-'; ' ' ])

let digit = Angstrom.(satisfy Lexical.is_digit)

let test_reads_items_separated_by_commas () =
  parses "commas"
    (Lexical.comma_separated digit)
    "1 , 2,3" [ '1'; '2'; '3' ]
    Alcotest.(list char)

let test_reports_a_comma_with_no_item_after_it () =
  rejects "trailing comma"
    Angstrom.(Lexical.comma_separated (digit <|> fail "expected a digit"))
    "1, x" ~message:"expected a digit" ~offset:3

let () =
  Alcotest.run "lexical"
    [
      ( "integer",
        [
          Alcotest.test_case "reads a positive integer" `Quick
            test_reads_a_positive_integer;
          Alcotest.test_case "reads a negative integer" `Quick
            test_reads_a_negative_integer;
          Alcotest.test_case "rejects a minus with no digits" `Quick
            test_rejects_a_minus_with_no_digits;
          Alcotest.test_case "rejects an integer out of range" `Quick
            test_rejects_an_integer_out_of_range;
        ] );
      ( "characters",
        [
          Alcotest.test_case "skips every kind of whitespace" `Quick
            test_skips_every_kind_of_whitespace;
          Alcotest.test_case "expect names the missing character" `Quick
            test_expect_names_the_missing_character;
          Alcotest.test_case
            "a word continues with letters, digits and underscores" `Quick
            test_a_word_continues_with_letters_digits_and_underscores;
        ] );
      ( "comma_separated",
        [
          Alcotest.test_case "reads items separated by commas" `Quick
            test_reads_items_separated_by_commas;
          Alcotest.test_case "reports a comma with no item after it" `Quick
            test_reports_a_comma_with_no_item_after_it;
        ] );
    ]
