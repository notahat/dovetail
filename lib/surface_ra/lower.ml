module Plan = Dovetail_plan
module Scalar = Dovetail_core.Scalar
module Row = Dovetail_core.Row
module Relation = Dovetail_core.Relation
module Expression = Dovetail_core.Expression

let lower_column_reference (reference : Ast.column_reference) :
    Row.column_reference =
  { qualifier = reference.qualifier; name = reference.name }

let lower_type_fields (fields : Ast.type_field list) : Row.kind =
  List.map
    (fun ({ qualifier; name; kind } : Ast.type_field) : Row.field ->
      { name; kind; qualifier })
    fields

let lower_row_type (type_expression : Ast.type_expression) : Row.kind =
  match type_expression.refinements with
  | [] -> lower_type_fields type_expression.fields
  | _ :: _ ->
      (* Parser.parse_row_type rejects any refinement clause, so a
         type_expression reaching this helper has an empty refinements list. *)
      assert false

let lower_refinement (refinement : Ast.refinement) : Relation.refinement =
  match refinement with
  | Primary_key references ->
      let column_name (reference : Ast.column_reference) =
        match reference.qualifier with
        | None -> reference.name
        (* Parser admits only bare identifiers inside a primary-key
           clause, so a qualified reference here is an upstream bug. *)
        | Some _ -> assert false
      in
      Relation.Primary_key (List.map column_name references)

let lower_projection (projection : Ast.projection) : Plan.Projection.t =
  Plan.Projection.of_references (List.map lower_column_reference projection)

let lower_comparison_op (op : Ast.comparison_op) : Expression.comparison_op =
  match op with
  | Equal -> Equal
  | NotEqual -> NotEqual
  | Less -> Less
  | LessEqual -> LessEqual
  | Greater -> Greater
  | GreaterEqual -> GreaterEqual

let rec lower_expression (expression : Ast.expression) :
    Plan.Logical.t Expression.t =
  match expression with
  | Literal value -> Literal value
  | Column reference -> Column (lower_column_reference reference)
  | Compare { left; op; right } ->
      Compare
        {
          left = lower_expression left;
          op = lower_comparison_op op;
          right = lower_expression right;
        }
  | And (left, right) -> And (lower_expression left, lower_expression right)
  | Or (left, right) -> Or (lower_expression left, lower_expression right)
  | Not operand -> Not (lower_expression operand)

let lower_relation_type (type_expression : Ast.type_expression) : Relation.kind
    =
  {
    row_kind = lower_type_fields type_expression.fields;
    refinements = List.map lower_refinement type_expression.refinements;
  }

(* Check that a positional relation-literal row supplies exactly one value
   per declared column. Rows are positional: a value's column is its index in
   the row, so alignment is already done and the only thing left to verify is
   the count. Per-cell value-kind checks happen in [Plan.Typecheck]. Raises
   [Failure] with a user-facing message on a length mismatch. *)
let check_row_arity (kind : Relation.kind) (row : Scalar.value list) : unit =
  let column_count = List.length kind.row_kind in
  let value_count = List.length row in
  if value_count <> column_count then
    failwith
      (Printf.sprintf
         "Relation literal: row has %d value(s) but the type declares %d \
          column(s)"
         value_count column_count)

let rec lower (ast : Ast.t) : Plan.Logical.t =
  match ast with
  | Relation_name name -> Scan { table = name }
  | Restrict { input; predicate } ->
      Restrict { input = lower input; predicate = lower_expression predicate }
  | Project { input; columns } ->
      Project { input = lower input; columns = lower_projection columns }
  | CrossProduct { left; right } ->
      CrossProduct { left = lower left; right = lower right }
  | Join { left; right; predicate } ->
      Restrict
        {
          input = CrossProduct { left = lower left; right = lower right };
          predicate = lower_expression predicate;
        }
  | Insert { table; source } -> Insert { table; source = lower source }
  | Unqualify { input } -> Requalify { input = lower input; qualifier = None }
  | Type { input = Type _ } -> failwith "type: input is already a type"
  | Type { input } -> Type_op { input = lower input }
  | Scalar_literal value -> Scalar_literal value
  | Row_literal fields ->
      let fields =
        List.map
          (fun (reference, value) -> (lower_column_reference reference, value))
          fields
      in
      Row_literal { fields }
  | Relation_literal { relation_type; rows } ->
      let kind = lower_relation_type relation_type in
      List.iter (check_row_arity kind) rows;
      Relation_literal { kind; rows }
  | Drop_table { table_name } -> Drop_table { table_name }
  | Create_table_empty { table_name; type_expression } ->
      Create_table
        {
          table_name;
          source = Relation_type_literal (lower_relation_type type_expression);
        }
  | Create_table_seeded { table_name; source } ->
      Create_table { table_name; source = lower source }
  | Catalog_source -> Catalog_source
  | Tables { input } -> Tables { input = lower input }
