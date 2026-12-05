open Dovetail_core

type t =
  | Create_table of { table_name : string; source : t }
  | CrossProduct of { left : t; right : t }
  | Drop_table of { table_name : string }
  | Expression of expression
  | Filter of { input : t; predicate : expression }
  | FullScan of { table : string }
  | HashJoin of {
      left : t;
      right : t;
      left_key_column : Row.column_reference;
      right_key_column : Row.column_reference;
    }
  | IndexedNestedLoopJoin of {
      outer : t;
      inner_table : string;
      inner_qualifier : string option;
      inner_predicate : expression option;
      outer_key_column : Row.column_reference;
      inner_position : [ `Left | `Right ];
    }
  | IndexLookup of { table : string; key : int64 }
  | Insert of { table : string; source : t }
  | NestedLoopJoin of { left : t; right : t; predicate : expression }
  | Project of { input : t; columns : Projection.t }
  | Relation_literal of { kind : Relation.kind; rows : Scalar.value list list }
  | Relation_type_literal of Relation.kind
  | Row_literal of { fields : (Row.column_reference * Scalar.value) list }
  | Row_type_literal of Row.kind
  | Tables
  | Type_op of { input : t }
  | Requalify of { input : t; qualifier : string }

and expression = subquery Expression.t
and subquery = { plan : t; runs : runs }
and runs = Once | Once_per_row

(* [row_kind]'s field names, comma-separated, for a plan's one-line form. *)
let column_names (row_kind : Row.kind) =
  String.concat ", " (List.map (fun (field : Row.field) -> field.name) row_kind)

(* Pretty-print [plan] starting at [indent] levels of two-space indentation.
   Each operator emits one header line ([Op] or [Op(arg)]) and recurses into
   its inputs at one more level of indent. The recursion terminates at the
   leaves, such as [FullScan] and [IndexLookup].

   The function is long because it is one dispatch over the [Physical.t]
   constructors, where each arm is a single [fprintf] tailored to its
   operator's parameters. Splitting per operator would add trivial helpers
   without making any individual line clearer. *)
let rec format_at formatter indent plan =
  let prefix = String.make (indent * 2) ' ' in
  match plan with
  | Create_table { table_name; source } ->
      Format.fprintf formatter "%sCreateTable(%s)@\n" prefix table_name;
      format_at formatter (indent + 1) source
  | CrossProduct { left; right } ->
      Format.fprintf formatter "%sCrossProduct@\n" prefix;
      format_at formatter (indent + 1) left;
      format_at formatter (indent + 1) right
  | Drop_table { table_name } ->
      Format.fprintf formatter "%sDropTable(%s)@\n" prefix table_name
  | Filter { input; predicate } ->
      Format.fprintf formatter "%sFilter(%a)@\n" prefix Expression.format
        predicate;
      format_at formatter (indent + 1) input;
      format_subqueries formatter (indent + 1) predicate
  | FullScan { table } ->
      Format.fprintf formatter "%sFullScan(%s)@\n" prefix table
  | HashJoin { left; right; left_key_column; right_key_column } ->
      Format.fprintf formatter "%sHashJoin(left_key=%s, right_key=%s)@\n" prefix
        (Row.format_column_reference left_key_column)
        (Row.format_column_reference right_key_column);
      format_at formatter (indent + 1) left;
      format_at formatter (indent + 1) right
  | IndexedNestedLoopJoin
      {
        outer;
        inner_table;
        inner_qualifier;
        inner_predicate;
        outer_key_column;
        inner_position;
      } ->
      let inner_position_label =
        match inner_position with `Left -> "Left" | `Right -> "Right"
      in
      let format_inner_qualifier formatter qualifier =
        Format.fprintf formatter ", inner_qualifier=%s" qualifier
      in
      let format_inner_predicate formatter predicate =
        Format.fprintf formatter ", inner_predicate=%a" Expression.format
          predicate
      in
      Format.fprintf formatter
        "%sIndexedNestedLoopJoin(inner=%s, outer_key=%s, inner_position=%s%a%a)@\n"
        prefix inner_table
        (Row.format_column_reference outer_key_column)
        inner_position_label
        (Format.pp_print_option format_inner_qualifier)
        inner_qualifier
        (Format.pp_print_option format_inner_predicate)
        inner_predicate;
      format_at formatter (indent + 1) outer;
      Option.iter (format_subqueries formatter (indent + 1)) inner_predicate
  | IndexLookup { table; key } ->
      Format.fprintf formatter "%sIndexLookup(%s, key=%Ld)@\n" prefix table key
  | Insert { table; source } ->
      Format.fprintf formatter "%sInsert(%s)@\n" prefix table;
      format_at formatter (indent + 1) source
  | NestedLoopJoin { left; right; predicate } ->
      Format.fprintf formatter "%sNestedLoopJoin(%a)@\n" prefix
        Expression.format predicate;
      format_at formatter (indent + 1) left;
      format_at formatter (indent + 1) right;
      format_subqueries formatter (indent + 1) predicate
  | Project { input; columns } ->
      Format.fprintf formatter "%sProject(%a)@\n" prefix Projection.format
        columns;
      format_at formatter (indent + 1) input
  | Relation_literal { kind; rows } ->
      let columns =
        List.map (fun (field : Row.field) -> field.name) kind.row_kind
      in
      Format.fprintf formatter "%sRelationLiteral(columns=%s, rows=%d)@\n"
        prefix
        (String.concat ", " columns)
        (List.length rows)
  | Relation_type_literal kind ->
      Format.fprintf formatter "%sRelationTypeLiteral(columns=%s)@\n" prefix
        (column_names kind.row_kind)
  | Row_literal { fields } ->
      let format_field formatter (reference, value) =
        Format.fprintf formatter "%s=%a"
          (Row.format_column_reference reference)
          Scalar.format value
      in
      let separator formatter () = Format.pp_print_string formatter ", " in
      Format.fprintf formatter "%sRowLiteral(%a)@\n" prefix
        (Format.pp_print_list ~pp_sep:separator format_field)
        fields
  | Row_type_literal row_kind ->
      Format.fprintf formatter "%sRowTypeLiteral(columns=%s)@\n" prefix
        (column_names row_kind)
  | Expression expression ->
      Format.fprintf formatter "%sExpression(%a)@\n" prefix Expression.format
        expression;
      format_subqueries formatter (indent + 1) expression
  | Tables -> Format.fprintf formatter "%sTables@\n" prefix
  | Type_op { input } ->
      Format.fprintf formatter "%sType@\n" prefix;
      format_at formatter (indent + 1) input
  | Requalify { input; qualifier } ->
      Format.fprintf formatter "%sRequalify(%s)@\n" prefix qualifier;
      format_at formatter (indent + 1) input

(* Print each subquery in [expression] as a [subquery:] line at [indent],
   with its plan one level deeper, so an operator's subqueries follow its
   inputs. A subquery that runs once says it's the same for every row, which
   stays true when it's nested in another subquery, where "runs once" could
   be taken to mean once per query. *)
and format_subqueries formatter indent expression =
  let prefix = String.make (indent * 2) ' ' in
  List.iter
    (fun { plan; runs } ->
      let label =
        match runs with
        | Once -> "subquery (same for every row):"
        | Once_per_row -> "subquery:"
      in
      Format.fprintf formatter "%s%s@\n" prefix label;
      format_at formatter (indent + 1) plan)
    (Expression.subqueries expression)

let format formatter plan = format_at formatter 0 plan

(* Look up [table] in [catalog] or raise a user-readable [Failure]. *)
let lookup_table_kind ~catalog table =
  match catalog table with
  | Some kind -> kind
  | None -> failwith (Printf.sprintf "Physical.kind_of: unknown table %S" table)

(* Build a [Relation.kind] that concatenates two row kinds in order and
   carries no refinements. Joins and the cross product all use this shape:
   derived relations don't keep refinements from their inputs. *)
let concatenated_kind left_row_kind right_row_kind : Relation.kind =
  { row_kind = left_row_kind @ right_row_kind; refinements = [] }

(* [kind] with every qualifier replaced by [qualifier], raising [Failure] if
   that would give two fields the same name. *)
let requalify_kind ~qualifier kind =
  match Relation.requalify_kind ~qualifier kind with
  | Ok kind -> kind
  | Error detail ->
      failwith (Printf.sprintf "Physical.kind_of: requalify: %s" detail)

let inner_row_kind ~catalog ~inner_table ~inner_qualifier =
  let table_kind = lookup_table_kind ~catalog inner_table in
  let inner_kind =
    match inner_qualifier with
    | None -> table_kind
    | Some qualifier -> requalify_kind ~qualifier table_kind
  in
  inner_kind.row_kind

let rec kind_of ~catalog (plan : t) : Relation.kind =
  match plan with
  | Create_table _ -> Result_kind.create_table
  | CrossProduct { left; right }
  | NestedLoopJoin { left; right; _ }
  | HashJoin { left; right; _ } ->
      concatenated_kind (kind_of ~catalog left).row_kind
        (kind_of ~catalog right).row_kind
  | Drop_table _ -> Result_kind.drop_table
  | Filter { input; _ } -> kind_of ~catalog input
  | FullScan { table } | IndexLookup { table; _ } ->
      lookup_table_kind ~catalog table
  | IndexedNestedLoopJoin
      { outer; inner_table; inner_qualifier; inner_position; _ } -> (
      let outer_row_kind = (kind_of ~catalog outer).row_kind in
      let inner_row_kind =
        inner_row_kind ~catalog ~inner_table ~inner_qualifier
      in
      match inner_position with
      | `Left -> concatenated_kind inner_row_kind outer_row_kind
      | `Right -> concatenated_kind outer_row_kind inner_row_kind)
  | Insert _ -> Result_kind.insert
  | Project { input; columns } ->
      let projected_kind, _project_row =
        Projection.resolve (kind_of ~catalog input) columns
      in
      projected_kind
  | Relation_literal { kind; rows = _ } -> kind
  | Row_literal _ ->
      (* A row has no relation kind. The [Type_op] evaluator handles a row
         input itself, including one wrapped in [Requalify]s, and
         [Typecheck] rejects a row input to every other operator, so no
         plan reaches this arm. *)
      assert false
  | Expression _ ->
      (* A scalar has no relation kind. The [Type_op] evaluator handles a
         scalar input itself, and [Typecheck] rejects a scalar input to
         every other operator, so no plan reaches this arm. *)
      assert false
  | Tables -> Result_kind.tables
  | Type_op _ | Relation_type_literal _ | Row_type_literal _ ->
      (* These yield a type, not a relation, so they have no relation kind
         of their own. [Lower] rejects a [type] over a type, and
         [Typecheck] rejects a type input to every other operator, so no
         plan reaches this arm. *)
      assert false
  | Requalify { input; qualifier } ->
      requalify_kind ~qualifier (kind_of ~catalog input)
