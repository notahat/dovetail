module Plan = Dovetail_plan
open Dovetail_core

let lower_column_reference (reference : Ast.column_reference) :
    Row.column_reference =
  { qualifier = reference.qualifier; name = reference.name }

let lower_projection (columns : Ast.column_reference list) : Plan.Projection.t =
  Plan.Projection.of_references (List.map lower_column_reference columns)

let lower_comparison_operator (operator : Ast.comparison_operator) :
    Expression.comparison_operator =
  match operator with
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
  | Compare { left; operator; right } ->
      Compare
        {
          left = lower_expression left;
          operator = lower_comparison_operator operator;
          right = lower_expression right;
        }
  | And (left, right) -> And (lower_expression left, lower_expression right)
  | Or (left, right) -> Or (lower_expression left, lower_expression right)
  | Not operand -> Not (lower_expression operand)

let lower (ast : Ast.t) : Plan.Logical.t =
  match ast with
  | Select { select_list; from; where } -> (
      let scan : Plan.Logical.t = Scan { table = from } in
      let filtered =
        match where with
        | None -> scan
        | Some predicate ->
            Restrict { input = scan; predicate = lower_expression predicate }
      in
      match select_list with
      | All -> filtered
      | Columns columns ->
          Project { input = filtered; columns = lower_projection columns })
