(** Tests for [Lower]. *)

open Dovetail_surface_ra_next
module Plan = Dovetail_plan

let logical_testable : Plan.Logical.t Alcotest.testable =
  Alcotest.testable (Fmt.of_to_string (fun _ -> "<logical-plan>")) ( = )

let positional value : Ast.argument = { label = None; value }
let named label value : Ast.argument = { label = Some label; value }
let call name arguments : Ast.t = Call { name; arguments }

let check_lowering_fails label expected_message ast =
  match Lower.lower ast with
  | _ -> Alcotest.failf "%s: expected lowering to fail" label
  | exception Failure message ->
      Alcotest.(check string) label expected_message message

let test_lowers_a_name_to_a_scan_of_that_table () =
  Alcotest.check logical_testable "users -> Scan users"
    (Scan { table = "users" })
    (Lower.lower (Name "users"))

let test_lowers_cross_to_a_cross_product () =
  Alcotest.check logical_testable "cross(users, orders)"
    (CrossProduct
       { left = Scan { table = "users" }; right = Scan { table = "orders" } })
    (Lower.lower
       (call "cross" [ positional (Name "users"); positional (Name "orders") ]))

let test_lowers_arguments_that_are_calls () =
  let inner =
    call "cross" [ positional (Name "users"); positional (Name "orders") ]
  in
  Alcotest.check logical_testable "cross(cross(users, orders), users)"
    (CrossProduct
       {
         left =
           CrossProduct
             {
               left = Scan { table = "users" };
               right = Scan { table = "orders" };
             };
         right = Scan { table = "users" };
       })
    (Lower.lower (call "cross" [ positional inner; positional (Name "users") ]))

let test_rejects_an_unknown_function () =
  check_lowering_fails "unknown" "frobnicate: no such function"
    (call "frobnicate" [ positional (Name "users") ])

let test_rejects_cross_with_the_wrong_number_of_arguments () =
  check_lowering_fails "one argument" "cross: expected 2 arguments, got 1"
    (call "cross" [ positional (Name "users") ])

let test_rejects_a_named_argument_cross_does_not_take () =
  check_lowering_fails "named" "cross: unexpected argument on:"
    (call "cross"
       [
         positional (Name "users");
         positional (Name "orders");
         named "on" (Name "matches");
       ])

let () =
  Alcotest.run "ra_next_lower"
    [
      ( "names",
        [
          Alcotest.test_case "lowers a name to a scan of that table" `Quick
            test_lowers_a_name_to_a_scan_of_that_table;
        ] );
      ( "calls",
        [
          Alcotest.test_case "lowers cross to a cross product" `Quick
            test_lowers_cross_to_a_cross_product;
          Alcotest.test_case "lowers arguments that are calls" `Quick
            test_lowers_arguments_that_are_calls;
          Alcotest.test_case "rejects an unknown function" `Quick
            test_rejects_an_unknown_function;
          Alcotest.test_case "rejects cross with the wrong number of arguments"
            `Quick test_rejects_cross_with_the_wrong_number_of_arguments;
          Alcotest.test_case "rejects a named argument cross doesn't take"
            `Quick test_rejects_a_named_argument_cross_does_not_take;
        ] );
    ]
