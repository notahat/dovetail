(** Tests for [Expression.map_subqueries]. *)

open Test_helpers

(* Render an [Expression.t] to a string via [Expression.format]. *)
let format_to_string expression =
  Format.asprintf "%a" Expression.format expression

let test_map_subqueries_keeps_an_expression_without_subqueries () =
  let expression : int Expression.t =
    And
      ( Compare
          {
            left = Column { qualifier = Some "users"; name = "id" };
            op = Equal;
            right = Literal (Scalar.Int64 1L);
          },
        Not (Column { qualifier = None; name = "active" }) )
  in
  let mapped : string Expression.t =
    Expression.map_subqueries string_of_int expression
  in
  Alcotest.(check string)
    "same expression" "users.id = 1 and not active" (format_to_string mapped)

let () =
  Alcotest.run "expression"
    [
      ( "map_subqueries",
        [
          Alcotest.test_case "keeps an expression without subqueries" `Quick
            test_map_subqueries_keeps_an_expression_without_subqueries;
        ] );
    ]
