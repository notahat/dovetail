(** Tests for [Expression.format].

    Exercises the formatter across every node kind and every precedence-driven
    paren-insertion case. Evaluation tests live in
    [test/execution/test_eval_expression.ml]. *)

open Dovetail_core
open Test_helpers

(* Render an [Expression.t] to a string via [Expression.format]. *)
let format_to_string expression =
  let buffer = Buffer.create 64 in
  let formatter = Format.formatter_of_buffer buffer in
  Expression.format formatter expression;
  Format.pp_print_flush formatter ();
  Buffer.contents buffer

let test_format_attribute_equals_int64_literal () =
  let rendered =
    format_to_string
      (expression_compare
         ~left:(expression_attribute_reference "id")
         ~operator:Equal
         ~right:(expression_literal (Scalar.Int64 3L)))
  in
  Alcotest.(check string) "id = 3" "id = 3" rendered

let test_format_attribute_equals_string_literal_quotes_string () =
  let rendered =
    format_to_string
      (expression_compare
         ~left:(expression_attribute_reference "name")
         ~operator:Equal
         ~right:(expression_literal (Scalar.String "Alice")))
  in
  Alcotest.(check string)
    "string literal is double-quoted" "name = \"Alice\"" rendered

let test_format_attribute_equals_bool_literal () =
  let rendered =
    format_to_string
      (expression_compare
         ~left:(expression_attribute_reference "active")
         ~operator:Equal
         ~right:(expression_literal (Scalar.Bool true)))
  in
  Alcotest.(check string) "bool literal as keyword" "active = true" rendered

let test_format_inequality_uses_angle_brackets () =
  let rendered =
    format_to_string
      (expression_compare
         ~left:(expression_attribute_reference "id")
         ~operator:Not_equal
         ~right:(expression_literal (Scalar.Int64 3L)))
  in
  Alcotest.(check string) "id <> 3" "id <> 3" rendered

let test_format_bare_attribute_renders_as_attribute_name () =
  let rendered = format_to_string (expression_attribute_reference "active") in
  Alcotest.(check string) "bare attribute renders as its name" "active" rendered

let test_format_bare_literal_renders_as_literal () =
  let rendered = format_to_string (expression_literal (Scalar.Bool true)) in
  Alcotest.(check string)
    "bare bool literal renders as the keyword" "true" rendered

let test_format_less_than () =
  let rendered =
    format_to_string
      (expression_compare
         ~left:(expression_attribute_reference "id")
         ~operator:Less
         ~right:(expression_literal (Scalar.Int64 3L)))
  in
  Alcotest.(check string) "id < 3" "id < 3" rendered

let test_format_less_equal () =
  let rendered =
    format_to_string
      (expression_compare
         ~left:(expression_attribute_reference "id")
         ~operator:Less_equal
         ~right:(expression_literal (Scalar.Int64 3L)))
  in
  Alcotest.(check string) "id <= 3" "id <= 3" rendered

let test_format_greater_than () =
  let rendered =
    format_to_string
      (expression_compare
         ~left:(expression_attribute_reference "id")
         ~operator:Greater
         ~right:(expression_literal (Scalar.Int64 3L)))
  in
  Alcotest.(check string) "id > 3" "id > 3" rendered

let test_format_greater_equal () =
  let rendered =
    format_to_string
      (expression_compare
         ~left:(expression_attribute_reference "id")
         ~operator:Greater_equal
         ~right:(expression_literal (Scalar.Int64 3L)))
  in
  Alcotest.(check string) "id >= 3" "id >= 3" rendered

let test_format_not_of_atom () =
  let rendered =
    format_to_string (expression_not (expression_attribute_reference "active"))
  in
  Alcotest.(check string) "not active" "not active" rendered

let test_format_not_of_comparison () =
  let rendered =
    format_to_string
      (expression_not
         (expression_compare
            ~left:(expression_attribute_reference "id")
            ~operator:Equal
            ~right:(expression_literal (Scalar.Int64 5L))))
  in
  Alcotest.(check string) "not id = 5" "not id = 5" rendered

let test_format_not_of_and_uses_parens () =
  (* [not (a and b)]: [and] binds looser than [not], so the [and] needs
     parens to keep the meaning when re-parsed. *)
  let rendered =
    format_to_string
      (expression_not
         (expression_and
            ~left:(expression_attribute_reference "a")
            ~right:(expression_attribute_reference "b")))
  in
  Alcotest.(check string) "not (a and b)" "not (a and b)" rendered

let test_format_stacked_not_omits_parens () =
  (* [not not active]: the inner [not] is also a [not], same precedence,
     no parens needed. *)
  let rendered =
    format_to_string
      (expression_not
         (expression_not (expression_attribute_reference "active")))
  in
  Alcotest.(check string) "not not active" "not not active" rendered

let test_format_and_renders_with_keyword () =
  let rendered =
    format_to_string
      (expression_and
         ~left:(expression_attribute_reference "active")
         ~right:
           (expression_compare
              ~left:(expression_attribute_reference "id")
              ~operator:Greater
              ~right:(expression_literal (Scalar.Int64 3L))))
  in
  Alcotest.(check string)
    "and binds looser than comparison: no parens around id > 3"
    "active and id > 3" rendered

let test_format_or_renders_with_keyword () =
  let rendered =
    format_to_string
      (expression_or
         ~left:(expression_attribute_reference "active")
         ~right:(expression_attribute_reference "inactive_flag"))
  in
  Alcotest.(check string)
    "active or inactive_flag" "active or inactive_flag" rendered

let test_format_and_inside_or_omits_parens () =
  (* [a or (b and c)] is the tree the parser builds for "a or b and c". The
     formatter should preserve the source form: no parens around the [and]
     because [and] binds tighter than [or]. *)
  let rendered =
    format_to_string
      (expression_or
         ~left:(expression_attribute_reference "a")
         ~right:
           (expression_and
              ~left:(expression_attribute_reference "b")
              ~right:(expression_attribute_reference "c")))
  in
  Alcotest.(check string) "a or b and c" "a or b and c" rendered

let test_format_or_inside_and_uses_parens () =
  (* [(a or b) and c] forces parens around the [or] because [and] binds
     tighter; without parens the rendering would re-parse as
     [a or (b and c)]. *)
  let rendered =
    format_to_string
      (expression_and
         ~left:
           (expression_or
              ~left:(expression_attribute_reference "a")
              ~right:(expression_attribute_reference "b"))
         ~right:(expression_attribute_reference "c"))
  in
  Alcotest.(check string) "(a or b) and c" "(a or b) and c" rendered

let test_format_and_right_associated_uses_parens () =
  (* Source [a and b and c] is parsed left-associatively, yielding
     [And (And a b) c]. The right-associated tree [And a (And b c)] is
     legal but doesn't come out of the parser; the formatter still
     handles it by parenthesising the right operand to preserve meaning. *)
  let rendered =
    format_to_string
      (expression_and
         ~left:(expression_attribute_reference "a")
         ~right:
           (expression_and
              ~left:(expression_attribute_reference "b")
              ~right:(expression_attribute_reference "c")))
  in
  Alcotest.(check string) "a and (b and c)" "a and (b and c)" rendered

let test_format_qualified_attributes_use_dot_form () =
  let rendered =
    format_to_string
      (expression_compare
         ~left:
           (expression_qualified_attribute_reference ~qualifier:"users"
              ~name:"id")
         ~operator:Equal
         ~right:
           (expression_qualified_attribute_reference ~qualifier:"orders"
              ~name:"user_id"))
  in
  Alcotest.(check string)
    "qualified attribute references render in dotted form"
    "users.id = orders.user_id" rendered

let test_format_exists_elides_the_subquery () =
  let rendered = format_to_string (expression_not (Exists "orders")) in
  Alcotest.(check string) "not exists(...)" "not exists(...)" rendered

let test_format_in_elides_the_subquery () =
  let rendered =
    format_to_string
      (In { value = expression_attribute_reference "id"; subquery = "users" })
  in
  Alcotest.(check string) "id in (...)" "id in (...)" rendered

let test_format_not_of_in_omits_parens () =
  let rendered =
    format_to_string
      (expression_not
         (In { value = expression_attribute_reference "id"; subquery = "users" }))
  in
  Alcotest.(check string) "not id in (...)" "not id in (...)" rendered

let test_format_only_elides_the_subquery () =
  let rendered =
    format_to_string
      (expression_compare
         ~left:(expression_attribute_reference "year")
         ~operator:Greater ~right:(Only "books"))
  in
  Alcotest.(check string) "year > only(...)" "year > only(...)" rendered

let () =
  Alcotest.run "expression_format"
    [
      ( "format",
        [
          Alcotest.test_case "attribute = int64 literal" `Quick
            test_format_attribute_equals_int64_literal;
          Alcotest.test_case "attribute = string literal quotes the string"
            `Quick test_format_attribute_equals_string_literal_quotes_string;
          Alcotest.test_case "attribute = bool literal" `Quick
            test_format_attribute_equals_bool_literal;
          Alcotest.test_case "inequality renders with <>" `Quick
            test_format_inequality_uses_angle_brackets;
          Alcotest.test_case "qualified attributes render in dotted form" `Quick
            test_format_qualified_attributes_use_dot_form;
          Alcotest.test_case "bare attribute renders as the attribute name"
            `Quick test_format_bare_attribute_renders_as_attribute_name;
          Alcotest.test_case "bare literal renders as the literal" `Quick
            test_format_bare_literal_renders_as_literal;
          Alcotest.test_case "less-than renders with <" `Quick
            test_format_less_than;
          Alcotest.test_case "less-or-equal renders with <=" `Quick
            test_format_less_equal;
          Alcotest.test_case "greater-than renders with >" `Quick
            test_format_greater_than;
          Alcotest.test_case "greater-or-equal renders with >=" `Quick
            test_format_greater_equal;
          Alcotest.test_case "and renders with the keyword" `Quick
            test_format_and_renders_with_keyword;
          Alcotest.test_case "or renders with the keyword" `Quick
            test_format_or_renders_with_keyword;
          Alcotest.test_case
            "and inside or omits parens because and binds tighter" `Quick
            test_format_and_inside_or_omits_parens;
          Alcotest.test_case
            "or inside and is parenthesised because and binds tighter" `Quick
            test_format_or_inside_and_uses_parens;
          Alcotest.test_case
            "right-associated and is parenthesised to preserve meaning" `Quick
            test_format_and_right_associated_uses_parens;
          Alcotest.test_case "not renders as 'not' followed by an atom" `Quick
            test_format_not_of_atom;
          Alcotest.test_case
            "not of a comparison binds the comparison tighter (no parens)"
            `Quick test_format_not_of_comparison;
          Alcotest.test_case "not of an and-expression parenthesises the and"
            `Quick test_format_not_of_and_uses_parens;
          Alcotest.test_case "stacked not omits parens" `Quick
            test_format_stacked_not_omits_parens;
          Alcotest.test_case "exists elides its subquery" `Quick
            test_format_exists_elides_the_subquery;
          Alcotest.test_case "in elides its subquery" `Quick
            test_format_in_elides_the_subquery;
          Alcotest.test_case "not of an in binds the in tighter (no parens)"
            `Quick test_format_not_of_in_omits_parens;
          Alcotest.test_case "only elides its subquery" `Quick
            test_format_only_elides_the_subquery;
        ] );
    ]
