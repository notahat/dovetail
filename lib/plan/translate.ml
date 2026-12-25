open Dovetail_core

(* The row kind of [plan]'s rows, worked out only when forced. A predicate
   over [plan] is translated with it, to mark its subqueries. *)
let lazy_row_kind ~find_table_kind plan =
  lazy (Physical.relation_kind_of ~find_table_kind plan).row_kind

(* [input] filtered by the logical [predicate]. [translate_predicate] turns
   [predicate] into a physical expression, given the row kind it's evaluated
   against: [input]'s. *)
let filter ~translate_predicate ~find_table_kind predicate (input : Physical.t)
    : Physical.t =
  Filter
    {
      input;
      predicate =
        translate_predicate
          ~row_kind:(lazy_row_kind ~find_table_kind input)
          predicate;
    }

(* [input] filtered by the conjuncts left over from a rewrite, or [input]
   itself if there are none. [translate_predicate] is as for [filter]. *)
let filter_by ~translate_predicate ~find_table_kind conjuncts input =
  match Expression.build_conjunction conjuncts with
  | None -> input
  | Some predicate ->
      filter ~translate_predicate ~find_table_kind predicate input

(* What translating any part of a query needs to know. [find_table] is
   [translate]'s argument. *)
type context = {
  find_table : string -> Table_summary.t option;
  is_in_subquery : bool;
}

(* Join [left] and [right], the sides already translated, keeping the pairs that
   [predicate] holds for. [translate_predicate] is as for [filter]. *)
let translate_join ~translate_predicate { find_table; is_in_subquery } ~left
    ~right ~predicate : Physical.t =
  let find_table_kind = Table_summary.find_kind find_table in
  match
    Join_choice.choose ~find_table ~is_in_subquery ~left ~right predicate
  with
  | Some (join, residual_conjuncts) ->
      filter_by ~translate_predicate ~find_table_kind residual_conjuncts join
  | None ->
      let joined_row_kind =
        lazy_row_kind ~find_table_kind (Cross_product { left; right })
      in
      Nested_loop_join
        {
          left = Access_path.use_key_range ~find_table_kind left;
          right = Access_path.use_key_range ~find_table_kind right;
          predicate = translate_predicate ~row_kind:joined_row_kind predicate;
        }

(* How often a subquery whose plan is [plan] needs to run, in an expression
   evaluated against rows of kind [row_kind]. It runs once unless one of its
   outer references names that row. [row_kind] is only forced if there are
   outer references to check. *)
let subquery_runs ~find_table_kind ~row_kind plan : Physical.runs =
  match Outer_references.find ~find_table_kind plan with
  | [] -> Once
  | outer_references ->
      let row_kind = Lazy.force row_kind in
      let names_the_row (reference : Row.attribute_reference) =
        Option.exists
          (fun qualifier -> Row.has_qualifier qualifier row_kind)
          reference.qualifier
      in
      if List.exists names_the_row outer_references then Once_per_row else Once

(* [entries] as single attributes of [input]. [find_table_kind] is consulted
   for [input]'s kind only when an entry asks for every attribute with a
   qualifier, so a projection of named attributes translates without one. *)
let expand_projection ~find_table_kind input entries : Projection.t =
  let input_row_kind = lazy_row_kind ~find_table_kind input in
  List.concat_map
    (fun (entry : Projection.entry) ->
      match entry with
      | Item item -> [ item ]
      | Every_attribute_of _ ->
          Projection.expand (Lazy.force input_row_kind) [ entry ])
    entries

(* [plan] translated, as a whole query or as part of one. *)
let rec translate_plan context (plan : Logical.t) : Physical.t =
  Access_path.use_key_range
    ~find_table_kind:(Table_summary.find_kind context.find_table)
    (translate_without_key_range context plan)

(* [plan] translated, but if it's a restrict that could read a range of a table,
   it's left as a [Filter] over the [Full_scan]. A join's sides are translated
   with this, so that it can choose how to use them first. *)
and translate_without_key_range context (plan : Logical.t) : Physical.t =
  let find_table_kind = Table_summary.find_kind context.find_table in
  let translate_predicate = translate_predicate context in
  match plan with
  | Scan { table_name } -> Full_scan { table_name }
  (* A join: must precede the general [Restrict] case below. *)
  | Restrict { input = Cross_product { left; right }; predicate } ->
      translate_join ~translate_predicate context
        ~left:(translate_without_key_range context left)
        ~right:(translate_without_key_range context right)
        ~predicate
  (* Use a key lookup if [input] is a table and [predicate] gives its key;
     otherwise, filter [input]. *)
  | Restrict { input; predicate } -> (
      let input = translate_plan context input in
      match Access_path.use_key_lookup ~find_table_kind input predicate with
      | Some (lookup, residual_conjuncts) ->
          filter_by ~translate_predicate ~find_table_kind residual_conjuncts
            lookup
      | None -> filter ~translate_predicate ~find_table_kind predicate input)
  | Project { input; entries } ->
      let input = translate_plan context input in
      Project
        { input; items = expand_projection ~find_table_kind input entries }
  | Cross_product { left; right } ->
      Cross_product
        {
          left = translate_plan context left;
          right = translate_plan context right;
        }
  | Relation_literal { kind; rows } -> Relation_literal { kind; rows }
  | Insert { table_name; source } ->
      Insert { table_name; source = translate_plan context source }
  | Requalify { input; qualifier } ->
      Requalify { input = translate_plan context input; qualifier }
  | Type_of { input } -> Type_of { input = translate_plan context input }
  | Expression expression ->
      (* A whole query that is an expression is read outside any row. *)
      Expression (translate_predicate ~row_kind:(lazy []) expression)
  | Row_literal { attribute_values } -> Row_literal { attribute_values }
  | Relation_type_literal kind -> Relation_type_literal kind
  | Row_type_literal row_kind -> Row_type_literal row_kind
  | Drop_table { table_name } -> Drop_table { table_name }
  | Create_index { table_name; attribute_name } ->
      Create_index { table_name; attribute_name }
  | Create_table { table_name; source; generated_attribute } ->
      Create_table
        {
          table_name;
          source = translate_plan context source;
          generated_attribute;
        }
  | Tables -> Tables

(* [predicate] with its subqueries translated, each marked with how often it
   needs to run when [predicate] is evaluated against rows of kind
   [row_kind]. *)
and translate_predicate context ~row_kind predicate =
  Expression.map_subqueries
    (fun subquery : Physical.subquery ->
      let plan =
        translate_plan { context with is_in_subquery = true } subquery
      in
      {
        plan;
        runs =
          subquery_runs
            ~find_table_kind:(Table_summary.find_kind context.find_table)
            ~row_kind plan;
      })
    predicate

let translate ~find_table plan =
  translate_plan { find_table; is_in_subquery = false } plan
