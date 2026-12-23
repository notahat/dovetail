(** End-to-end tests of how much work queries do.

    [test_pipeline] checks that queries give the right rows. These tests check
    that they use key lookups and key lookup joins to get them. *)

open Test_helpers
module Execution = Dovetail_execution

let check_work_counts ~rows_scanned ~key_lookups ~row_pairs
    (work_counts : Execution.Work_counts.t) =
  Alcotest.(check int) "rows scanned" rows_scanned work_counts.rows_scanned;
  Alcotest.(check int) "key lookups" key_lookups work_counts.key_lookups;
  Alcotest.(check int) "row pairs" row_pairs work_counts.row_pairs

let check_query_work ?extra_user_count ~rows_scanned ~key_lookups ~row_pairs
    query =
  check_work_counts ~rows_scanned ~key_lookups ~row_pairs
    (count_query_work ?extra_user_count query)

(* [check_query_work], but with many more users than orders, so that looking up
   each order's user takes less work than reading them all. *)
let extra_user_count = 20
let check_query_work_with_many_users = check_query_work ~extra_user_count
let user_count = List.length expected_users_rows
let order_count = List.length expected_orders_rows

let test_restrict_on_key_does_one_lookup () =
  check_query_work ~rows_scanned:0 ~key_lookups:1 ~row_pairs:0
    "users | restrict id = 1 and active"

let test_join_on_key_does_a_lookup_per_outer_row () =
  check_query_work_with_many_users ~rows_scanned:order_count
    ~key_lookups:order_count ~row_pairs:0
    "users | join orders, on: users.id = orders.user_id"

(* A SQL join written with [WHERE] gets the same key lookup join as the RA [join]
   above, since both lower to a restrict over a cross product. *)
let test_sql_join_in_where_on_key_does_a_lookup_per_outer_row () =
  check_work_counts ~rows_scanned:order_count ~key_lookups:order_count
    ~row_pairs:0
    (count_sql_query_work ~extra_user_count
       "SELECT * FROM users, orders WHERE users.id = orders.user_id")

(* [JOIN ... ON] lowers to the same plan as the join in [WHERE] above, so it
   gets the same key lookup join. *)
let test_sql_join_on_key_does_a_lookup_per_outer_row () =
  check_work_counts ~rows_scanned:order_count ~key_lookups:order_count
    ~row_pairs:0
    (count_sql_query_work ~extra_user_count
       "SELECT * FROM users JOIN orders ON users.id = orders.user_id")

let test_join_without_key_considers_every_pair () =
  check_query_work ~rows_scanned:(user_count + order_count) ~key_lookups:0
    ~row_pairs:(user_count * order_count)
    "users | join orders, on: users.id < orders.user_id"

let test_key_restrict_after_another_does_one_lookup () =
  check_query_work ~rows_scanned:0 ~key_lookups:1 ~row_pairs:0
    "users | restrict active | restrict id = 1"

let test_join_condition_after_another_restrict_uses_an_key_lookup_join () =
  check_query_work_with_many_users ~rows_scanned:order_count
    ~key_lookups:order_count ~row_pairs:0
    "users | cross orders | restrict users.active | restrict users.id = \
     orders.user_id"

let test_join_with_a_filtered_inner_considers_no_pairs () =
  check_query_work_with_many_users ~rows_scanned:order_count
    ~key_lookups:order_count ~row_pairs:0
    "join (users | restrict id > 2), orders, on: users.id = orders.user_id"

let test_join_prefers_an_unfiltered_inner () =
  (* Two orders cost more than 5, so only two users are looked up. *)
  check_query_work ~rows_scanned:order_count ~key_lookups:2 ~row_pairs:0
    "join users, (orders | restrict amount > 5), on: users.id = orders.id"

(* Check that [query] looks up user 1 once, scans the orders and hash joins
   them, so only user 1's two orders are paired with it. *)
let check_looks_up_user_one_once query =
  check_query_work ~rows_scanned:order_count ~key_lookups:1 ~row_pairs:2 query

let test_join_with_one_inner_row_looks_it_up_once () =
  check_looks_up_user_one_once
    "join (users | restrict id = 1), orders, on: users.id = orders.user_id"

(* [exists] stops at the first order, so the subquery scans one row. *)
let test_join_with_an_inner_filtered_by_exists_considers_no_pairs () =
  check_query_work_with_many_users ~rows_scanned:(order_count + 1)
    ~key_lookups:order_count ~row_pairs:0
    "join (users | restrict exists(orders)), orders, on: users.id = \
     orders.user_id"

(* The first user looked up is Alice, whose id matches the first order. Bob's
   isn't among the values read so far, so a second run reads them all. *)
let test_join_with_an_inner_filtered_by_in_considers_no_pairs () =
  check_query_work_with_many_users
    ~rows_scanned:(order_count + 1 + order_count)
    ~key_lookups:order_count ~row_pairs:0
    "join (users | restrict id in (orders | project user_id)), orders, on: \
     users.id = orders.user_id"

(* The subquery uses the users row, so users stays a filtered side, scanned
   with the subquery run once per user. Four users have orders and pass, and
   the hash join pairs each with only their own orders. *)
let test_join_with_a_side_filtered_by_a_correlated_subquery_pairs_only_matches
    () =
  check_query_work ~rows_scanned:(25 + order_count) ~key_lookups:0
    ~row_pairs:order_count
    "join (users | restrict exists(orders | restrict user_id = users.id)), \
     orders, on: users.id = orders.user_id"

(* The restrict below the [as] stops users being a key lookup join's inner, so
   the hash join reads both tables. Alice, Carol and Dave are active, with
   two, two and no orders. *)
let test_join_with_a_restrict_below_the_as_pairs_only_matches () =
  check_query_work ~rows_scanned:(user_count + order_count) ~key_lookups:0
    ~row_pairs:4
    "join ((users | restrict active) as u), orders, on: u.id = orders.user_id"

(* Two orders each for users 1 and 3 give four pairs each, and one each for
   users 2 and 5 give one pair each. *)
let test_self_join_on_an_attribute_that_is_not_a_key_pairs_only_matches () =
  check_query_work ~rows_scanned:(order_count * 2) ~key_lookups:0 ~row_pairs:10
    "(orders as a) | join (orders as b), on: a.user_id = b.user_id"

let test_join_with_a_projected_side_pairs_only_matches () =
  check_query_work ~rows_scanned:(user_count + order_count) ~key_lookups:0
    ~row_pairs:order_count
    "join (users | project id, name), orders, on: users.id = orders.user_id"

let check_rows_scanned rows_scanned query =
  check_query_work ~rows_scanned ~key_lookups:0 ~row_pairs:0 query

(* No order costs more than 100, so the subquery reads every order, once. *)
let test_an_uncorrelated_exists_runs_once () =
  check_rows_scanned (user_count + order_count)
    "users | restrict exists(orders | restrict amount > 100)"

let test_an_uncorrelated_only_runs_once () =
  check_rows_scanned (user_count + order_count)
    "users | restrict id = only(orders | restrict amount = 8 | project user_id)"

(* Alice's id matches the first order. Bob's isn't among the values read so
   far, so a second run reads them all. *)
let test_an_uncorrelated_in_runs_at_most_twice () =
  check_rows_scanned
    (user_count + 1 + order_count)
    "users | restrict id in (orders | project user_id)"

let test_an_in_whose_values_all_match_runs_at_most_twice () =
  check_rows_scanned
    (order_count + 1 + user_count)
    "orders | restrict user_id in (users | project id)"

(* The middle subquery runs once per user, and reads every order for the
   active users, for whom the innermost subquery finds nothing. The innermost
   subquery runs once per user too, not once per order, and reads every user
   when it finds nothing. *)
let test_a_nested_subquery_runs_once_per_enclosing_row () =
  check_rows_scanned 47
    "users | restrict exists(orders | restrict exists((users as u) | restrict \
     u.id = users.id and not u.active))"

let test_an_in_checked_once_stops_at_the_first_match () =
  check_query_work ~rows_scanned:1 ~key_lookups:1 ~row_pairs:0
    "users | restrict id = 1 and id in (orders | project user_id)"

(* Each user's subquery reads orders until it finds one of theirs, or reads
   them all. *)
let test_a_correlated_subquery_still_runs_once_per_row () =
  check_rows_scanned 25
    "users | restrict exists(orders | restrict user_id = users.id)"

let check_does_a_lookup_per_order query =
  check_query_work_with_many_users ~rows_scanned:order_count
    ~key_lookups:order_count ~row_pairs:0 query

let test_join_with_a_renamed_inner_considers_no_pairs () =
  check_does_a_lookup_per_order
    "(users as u) | join orders, on: u.id = orders.user_id"

let test_join_with_a_renamed_and_filtered_inner_considers_no_pairs () =
  check_does_a_lookup_per_order
    "(users as u) | restrict u.active | join orders, on: u.id = orders.user_id"

let test_self_join_considers_no_pairs () =
  check_does_a_lookup_per_order
    "join orders, (orders as o), on: orders.user_id = o.id"

let test_key_restrict_above_a_join_looks_up_one_row_from_each_side () =
  check_query_work ~rows_scanned:0 ~key_lookups:2 ~row_pairs:0
    "users | join orders, on: users.id = orders.user_id | restrict orders.id = \
     2"

let test_restrict_on_the_inner_above_a_join_considers_no_pairs () =
  check_does_a_lookup_per_order
    "users | join orders, on: users.id = orders.user_id | restrict users.active"

let test_restrict_on_the_inner's_key_above_a_join_looks_it_up_once () =
  check_looks_up_user_one_once
    "users | join orders, on: users.id = orders.user_id | restrict users.id = 1"

let test_key_restrict_above_nested_joins_looks_up_one_row_per_table () =
  check_query_work ~rows_scanned:0 ~key_lookups:3 ~row_pairs:0
    "users | join orders, on: users.id = orders.user_id | join (users as m), \
     on: orders.id = m.id | restrict orders.id = 2"

let test_conditions_above_nested_products_consider_no_pairs () =
  (* Each order is matched with a user by key, then with another. *)
  check_query_work_with_many_users ~rows_scanned:order_count
    ~key_lookups:(2 * order_count) ~row_pairs:0
    "users | cross orders | cross (users as m) | restrict users.id = \
     orders.user_id and orders.id = m.id"

let test_restrict_on_a_renamed_table's_key_does_one_lookup () =
  check_query_work ~rows_scanned:0 ~key_lookups:1 ~row_pairs:0
    "(users as u) | restrict u.id = 1 and u.active"

let test_join_with_one_renamed_inner_row_looks_it_up_once () =
  check_looks_up_user_one_once
    "(users as u) | restrict u.id = 1 | join orders, on: u.id = orders.user_id"

let test_restrict_on_a_renamed_inner's_key_above_a_join_looks_it_up_once () =
  check_looks_up_user_one_once
    "(users as u) | join orders, on: u.id = orders.user_id | restrict u.id = 1"

let test_key_restrict_above_a_project_does_one_lookup () =
  check_query_work ~rows_scanned:0 ~key_lookups:1 ~row_pairs:0
    "users | project id, name | restrict id = 1"

let test_restrict_on_a_key_renamed_by_a_project_does_one_lookup () =
  check_query_work ~rows_scanned:0 ~key_lookups:1 ~row_pairs:0
    "users | project id as user_id, name | restrict user_id = 1"

let test_join_condition_above_a_project_uses_an_key_lookup_join () =
  check_does_a_lookup_per_order
    "users | cross orders | project users.id as buyer, name, user_id | \
     restrict buyer = user_id"

let test_key_restrict_above_a_renamed_restrict_does_one_lookup () =
  check_query_work ~rows_scanned:0 ~key_lookups:1 ~row_pairs:0
    "((users | restrict active) as u) | restrict u.id = 1"

let test_key_restrict_above_a_renamed_project_does_one_lookup () =
  check_query_work ~rows_scanned:0 ~key_lookups:1 ~row_pairs:0
    "((users | project id, name) as u) | restrict u.id = 1"

let test_join_condition_above_a_renamed_project_uses_an_key_lookup_join () =
  check_does_a_lookup_per_order
    "((users | cross orders | project users.id as buyer, name, user_id) as p) \
     | restrict p.buyer = p.user_id"

let test_restrict_above_a_join_still_allows_a_renamed_inner () =
  check_does_a_lookup_per_order
    "(users as u) | join orders, on: u.id = orders.user_id | restrict u.active"

let () =
  Alcotest.run "query_work"
    [
      ( "restricts above an as",
        [
          Alcotest.test_case
            "a key restrict above a renamed restrict does one lookup" `Quick
            test_key_restrict_above_a_renamed_restrict_does_one_lookup;
          Alcotest.test_case
            "a key restrict above a renamed project does one lookup" `Quick
            test_key_restrict_above_a_renamed_project_does_one_lookup;
          Alcotest.test_case
            "a join condition above a renamed project uses a key lookup join"
            `Quick
            test_join_condition_above_a_renamed_project_uses_an_key_lookup_join;
          Alcotest.test_case
            "a restrict above a join still allows a renamed inner" `Quick
            test_restrict_above_a_join_still_allows_a_renamed_inner;
        ] );
      ( "restricts above a project",
        [
          Alcotest.test_case "a key restrict above a project does one lookup"
            `Quick test_key_restrict_above_a_project_does_one_lookup;
          Alcotest.test_case
            "a restrict on a key renamed by a project does one lookup" `Quick
            test_restrict_on_a_key_renamed_by_a_project_does_one_lookup;
          Alcotest.test_case
            "a join condition above a project uses a key lookup join" `Quick
            test_join_condition_above_a_project_uses_an_key_lookup_join;
        ] );
      ( "key lookups on renamed tables",
        [
          Alcotest.test_case
            "a restrict on a renamed table's key does one lookup" `Quick
            test_restrict_on_a_renamed_table's_key_does_one_lookup;
          Alcotest.test_case
            "a join with one renamed inner row looks it up once" `Quick
            test_join_with_one_renamed_inner_row_looks_it_up_once;
          Alcotest.test_case
            "a restrict on a renamed inner's key above a join looks it up once"
            `Quick
            test_restrict_on_a_renamed_inner's_key_above_a_join_looks_it_up_once;
        ] );
      ( "restricts above nested joins",
        [
          Alcotest.test_case
            "a key restrict above nested joins looks up one row per table"
            `Quick
            test_key_restrict_above_nested_joins_looks_up_one_row_per_table;
          Alcotest.test_case
            "join conditions above nested products consider no pairs" `Quick
            test_conditions_above_nested_products_consider_no_pairs;
        ] );
      ( "restricts above a join",
        [
          Alcotest.test_case
            "a key restrict above a join looks up one row from each side" `Quick
            test_key_restrict_above_a_join_looks_up_one_row_from_each_side;
          Alcotest.test_case
            "a restrict on the inner above a join considers no pairs" `Quick
            test_restrict_on_the_inner_above_a_join_considers_no_pairs;
          Alcotest.test_case
            "a restrict on the inner's key above a join looks it up once" `Quick
            test_restrict_on_the_inner's_key_above_a_join_looks_it_up_once;
        ] );
      ( "renamed inner",
        [
          Alcotest.test_case "a join with a renamed inner considers no pairs"
            `Quick test_join_with_a_renamed_inner_considers_no_pairs;
          Alcotest.test_case
            "a join with a renamed and filtered inner considers no pairs" `Quick
            test_join_with_a_renamed_and_filtered_inner_considers_no_pairs;
          Alcotest.test_case "a self-join considers no pairs" `Quick
            test_self_join_considers_no_pairs;
        ] );
      ( "filtered inner",
        [
          Alcotest.test_case "a join with a filtered inner considers no pairs"
            `Quick test_join_with_a_filtered_inner_considers_no_pairs;
          Alcotest.test_case "a join prefers an unfiltered inner" `Quick
            test_join_prefers_an_unfiltered_inner;
          Alcotest.test_case "a join with one inner row looks it up once" `Quick
            test_join_with_one_inner_row_looks_it_up_once;
          Alcotest.test_case
            "a join with an inner filtered by exists considers no pairs" `Quick
            test_join_with_an_inner_filtered_by_exists_considers_no_pairs;
          Alcotest.test_case
            "a join with an inner filtered by in considers no pairs" `Quick
            test_join_with_an_inner_filtered_by_in_considers_no_pairs;
          Alcotest.test_case
            "a join with a side filtered by a correlated subquery pairs only \
             matches"
            `Quick
            test_join_with_a_side_filtered_by_a_correlated_subquery_pairs_only_matches;
        ] );
      ( "hash joins",
        [
          Alcotest.test_case
            "a join with a restrict below the as pairs only matches" `Quick
            test_join_with_a_restrict_below_the_as_pairs_only_matches;
          Alcotest.test_case
            "a self-join on an attribute that is not a key pairs only matches"
            `Quick
            test_self_join_on_an_attribute_that_is_not_a_key_pairs_only_matches;
          Alcotest.test_case "a join with a projected side pairs only matches"
            `Quick test_join_with_a_projected_side_pairs_only_matches;
        ] );
      ( "subqueries that run once",
        [
          Alcotest.test_case "an uncorrelated exists runs once" `Quick
            test_an_uncorrelated_exists_runs_once;
          Alcotest.test_case "an uncorrelated only runs once" `Quick
            test_an_uncorrelated_only_runs_once;
          Alcotest.test_case "an uncorrelated in runs at most twice" `Quick
            test_an_uncorrelated_in_runs_at_most_twice;
          Alcotest.test_case "an in whose values all match runs at most twice"
            `Quick test_an_in_whose_values_all_match_runs_at_most_twice;
          Alcotest.test_case "a nested subquery runs once per enclosing row"
            `Quick test_a_nested_subquery_runs_once_per_enclosing_row;
          Alcotest.test_case "an in checked once stops at the first match"
            `Quick test_an_in_checked_once_stops_at_the_first_match;
          Alcotest.test_case "a correlated subquery still runs once per row"
            `Quick test_a_correlated_subquery_still_runs_once_per_row;
        ] );
      ( "merged restricts",
        [
          Alcotest.test_case
            "a restrict on the key after another restrict does one lookup"
            `Quick test_key_restrict_after_another_does_one_lookup;
          Alcotest.test_case
            "a join condition after another restrict uses a key lookup join"
            `Quick
            test_join_condition_after_another_restrict_uses_an_key_lookup_join;
        ] );
      ( "existing rewrites",
        [
          Alcotest.test_case "a restrict on the key does one lookup" `Quick
            test_restrict_on_key_does_one_lookup;
          Alcotest.test_case "a join on a key does a lookup per outer row"
            `Quick test_join_on_key_does_a_lookup_per_outer_row;
          Alcotest.test_case "a SQL join on a key does a lookup per outer row"
            `Quick test_sql_join_in_where_on_key_does_a_lookup_per_outer_row;
          Alcotest.test_case "a SQL JOIN ... ON on a key does a lookup per row"
            `Quick test_sql_join_on_key_does_a_lookup_per_outer_row;
          Alcotest.test_case
            "a join without a key equality considers every pair" `Quick
            test_join_without_key_considers_every_pair;
        ] );
    ]
