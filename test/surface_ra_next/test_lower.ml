(** Tests for [Lower]. *)

open Dovetail_surface_ra_next
module Plan = Dovetail_plan

let logical_testable : Plan.Logical.t Alcotest.testable =
  Alcotest.testable (Fmt.of_to_string (fun _ -> "<logical-plan>")) ( = )

let test_lowers_a_name_to_a_scan_of_that_table () =
  Alcotest.check logical_testable "users -> Scan users"
    (Scan { table = "users" })
    (Lower.lower (Name "users"))

let () =
  Alcotest.run "ra_next_lower"
    [
      ( "names",
        [
          Alcotest.test_case "lowers a name to a scan of that table" `Quick
            test_lowers_a_name_to_a_scan_of_that_table;
        ] );
    ]
