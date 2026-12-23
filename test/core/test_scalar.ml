(** Tests for [Scalar.format] and [Scalar.to_string], the canonical source-like
    renderer for runtime values, [Scalar.kind_to_string], and the kind checks
    [Scalar.accepts] and [Scalar.comparable]. *)

open Dovetail_core

(* Render via [Scalar.format] into a string so the tests can compare against
   the expected source text. *)
let format_to_string value =
  let buffer = Buffer.create 32 in
  let formatter = Format.formatter_of_buffer buffer in
  Scalar.format formatter value;
  Format.pp_print_flush formatter ();
  Buffer.contents buffer

let test_format_int64_renders_bare_digits () =
  Alcotest.(check string)
    "positive int64 has no decoration" "42"
    (format_to_string (Scalar.Int64 42L));
  Alcotest.(check string)
    "negative int64 keeps its sign" "-7"
    (format_to_string (Scalar.Int64 (-7L)));
  Alcotest.(check string)
    "zero renders as 0" "0"
    (format_to_string (Scalar.Int64 0L))

let test_format_string_quotes_with_double_quotes () =
  Alcotest.(check string)
    "non-empty string is wrapped in double quotes" {|"Alice"|}
    (format_to_string (Scalar.String "Alice"));
  Alcotest.(check string)
    "empty string renders as a bare quote pair" {|""|}
    (format_to_string (Scalar.String ""))

let test_format_string_escapes_quotes_and_backslashes () =
  Alcotest.(check string)
    "escaped" {|"say \"hi\" \\ bye"|}
    (format_to_string (Scalar.String {|say "hi" \ bye|}))

let test_format_bool_renders_lowercase_keywords () =
  Alcotest.(check string)
    "true keyword" "true"
    (format_to_string (Scalar.Bool true));
  Alcotest.(check string)
    "false keyword" "false"
    (format_to_string (Scalar.Bool false))

let test_format_none_renders_the_keyword () =
  Alcotest.(check string) "none keyword" "none" (format_to_string Scalar.None)

let test_kind_of_none_raises () =
  Alcotest.check_raises "none has no kind"
    (Invalid_argument "Scalar.kind_of: none has no kind of its own") (fun () ->
      ignore (Scalar.kind_of Scalar.None))

let test_kind_to_string_spells_lowercase_keywords () =
  Alcotest.(check string)
    "int64 keyword" "int64"
    (Scalar.kind_to_string Scalar.Int64);
  Alcotest.(check string)
    "string keyword" "string"
    (Scalar.kind_to_string Scalar.String);
  Alcotest.(check string)
    "bool keyword" "bool"
    (Scalar.kind_to_string Scalar.Bool)

let test_kind_to_string_marks_an_optional_type () =
  Alcotest.(check string)
    "optional string" "string?"
    (Scalar.kind_to_string (Scalar.Optional Scalar.String))

let test_to_string_matches_format_output () =
  Alcotest.(check string)
    "Int64"
    (format_to_string (Scalar.Int64 42L))
    (Scalar.to_string (Scalar.Int64 42L));
  Alcotest.(check string)
    "String"
    (format_to_string (Scalar.String "Alice"))
    (Scalar.to_string (Scalar.String "Alice"));
  Alcotest.(check string)
    "Bool"
    (format_to_string (Scalar.Bool true))
    (Scalar.to_string (Scalar.Bool true))

let test_accepts_the_expected_kind () =
  Alcotest.(check bool)
    "int64 where int64 is expected" true
    (Scalar.accepts ~expected:Scalar.Int64 Scalar.Int64)

let test_accepts_rejects_another_kind () =
  Alcotest.(check bool)
    "string where int64 is expected" false
    (Scalar.accepts ~expected:Scalar.Int64 Scalar.String)

let test_accepts_a_present_value_where_optional_is_expected () =
  Alcotest.(check bool)
    "string where string? is expected" true
    (Scalar.accepts ~expected:(Scalar.Optional Scalar.String) Scalar.String)

let test_accepts_rejects_optional_where_present_is_expected () =
  Alcotest.(check bool)
    "string? where string is expected" false
    (Scalar.accepts ~expected:Scalar.String (Scalar.Optional Scalar.String))

let test_accepts_rejects_another_kind_where_optional_is_expected () =
  Alcotest.(check bool)
    "int64 where string? is expected" false
    (Scalar.accepts ~expected:(Scalar.Optional Scalar.String) Scalar.Int64)

let test_comparable_allows_the_same_kind () =
  Alcotest.(check bool)
    "string with string" true
    (Scalar.comparable Scalar.String Scalar.String)

let test_comparable_rejects_different_kinds () =
  Alcotest.(check bool)
    "bool with int64" false
    (Scalar.comparable Scalar.Bool Scalar.Int64)

let test_comparable_allows_optional_on_either_side () =
  Alcotest.(check bool)
    "string? with string" true
    (Scalar.comparable (Scalar.Optional Scalar.String) Scalar.String);
  Alcotest.(check bool)
    "string with string?" true
    (Scalar.comparable Scalar.String (Scalar.Optional Scalar.String))

let test_comparable_allows_optional_on_both_sides () =
  Alcotest.(check bool)
    "int64? with int64?" true
    (Scalar.comparable (Scalar.Optional Scalar.Int64)
       (Scalar.Optional Scalar.Int64))

let test_comparable_rejects_optional_of_another_kind () =
  Alcotest.(check bool)
    "int64 with string?" false
    (Scalar.comparable Scalar.Int64 (Scalar.Optional Scalar.String))

let test_fits_takes_none_where_optional_is_expected () =
  Alcotest.(check bool)
    "none in a string? attribute" true
    (Scalar.fits ~expected:(Scalar.Optional Scalar.String) Scalar.None)

let test_fits_rejects_none_where_present_is_expected () =
  Alcotest.(check bool)
    "none in a string attribute" false
    (Scalar.fits ~expected:Scalar.String Scalar.None)

let test_fits_takes_a_present_value_where_optional_is_expected () =
  Alcotest.(check bool)
    "a string in a string? attribute" true
    (Scalar.fits ~expected:(Scalar.Optional Scalar.String) (Scalar.String "x"))

let test_fits_rejects_a_value_of_another_kind () =
  Alcotest.(check bool)
    "an int64 in a string? attribute" false
    (Scalar.fits ~expected:(Scalar.Optional Scalar.String) (Scalar.Int64 1L))

let () =
  Alcotest.run "scalar"
    [
      ( "format",
        [
          Alcotest.test_case "Int64 renders as bare digits" `Quick
            test_format_int64_renders_bare_digits;
          Alcotest.test_case "String is wrapped in double quotes" `Quick
            test_format_string_quotes_with_double_quotes;
          Alcotest.test_case "strings escape quotes and backslashes" `Quick
            test_format_string_escapes_quotes_and_backslashes;
          Alcotest.test_case "Bool renders as the lowercase keyword" `Quick
            test_format_bool_renders_lowercase_keywords;
          Alcotest.test_case "none renders as the keyword" `Quick
            test_format_none_renders_the_keyword;
        ] );
      ( "kind_of",
        [ Alcotest.test_case "raises on none" `Quick test_kind_of_none_raises ]
      );
      ( "kind_to_string",
        [
          Alcotest.test_case "spells the lowercase type keyword" `Quick
            test_kind_to_string_spells_lowercase_keywords;
          Alcotest.test_case "marks an optional type with ?" `Quick
            test_kind_to_string_marks_an_optional_type;
        ] );
      ( "to_string",
        [
          Alcotest.test_case "matches the Format.formatter output across kinds"
            `Quick test_to_string_matches_format_output;
        ] );
      ( "accepts",
        [
          Alcotest.test_case "accepts the expected kind" `Quick
            test_accepts_the_expected_kind;
          Alcotest.test_case "rejects another kind" `Quick
            test_accepts_rejects_another_kind;
          Alcotest.test_case
            "accepts a present value where optional is expected" `Quick
            test_accepts_a_present_value_where_optional_is_expected;
          Alcotest.test_case "rejects optional where present is expected" `Quick
            test_accepts_rejects_optional_where_present_is_expected;
          Alcotest.test_case "rejects another kind where optional is expected"
            `Quick test_accepts_rejects_another_kind_where_optional_is_expected;
        ] );
      ( "fits",
        [
          Alcotest.test_case "takes none where optional is expected" `Quick
            test_fits_takes_none_where_optional_is_expected;
          Alcotest.test_case "rejects none where present is expected" `Quick
            test_fits_rejects_none_where_present_is_expected;
          Alcotest.test_case "takes a present value where optional is expected"
            `Quick test_fits_takes_a_present_value_where_optional_is_expected;
          Alcotest.test_case "rejects a value of another kind" `Quick
            test_fits_rejects_a_value_of_another_kind;
        ] );
      ( "comparable",
        [
          Alcotest.test_case "allows the same kind on both sides" `Quick
            test_comparable_allows_the_same_kind;
          Alcotest.test_case "rejects different kinds" `Quick
            test_comparable_rejects_different_kinds;
          Alcotest.test_case "allows optional on either side" `Quick
            test_comparable_allows_optional_on_either_side;
          Alcotest.test_case "allows optional on both sides" `Quick
            test_comparable_allows_optional_on_both_sides;
          Alcotest.test_case "rejects optional of another kind" `Quick
            test_comparable_rejects_optional_of_another_kind;
        ] );
    ]
