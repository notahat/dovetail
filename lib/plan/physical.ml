open Dovetail_core

type t =
  | Create_table of {
      table_name : string;
      source : t;
      generated_attribute : string option;
    }
  | Cross_product of { left : t; right : t }
  | Drop_table of { table_name : string }
  | Create_index of { table_name : string; attribute_name : string }
  | Expression of expression
  | Filter of { input : t; predicate : expression }
  | Full_scan of { table_name : string }
  | Hash_join of {
      left : t;
      right : t;
      left_join_reference : Row.attribute_reference;
      right_join_reference : Row.attribute_reference;
      build_side : [ `Left | `Right ];
    }
  | Lookup_join of {
      outer : t;
      inner_table_name : string;
      inner_qualifier : string option;
      inner_predicate : expression option;
      lookup : lookup;
      inner_position : [ `Left | `Right ];
    }
  | Key_range_scan of { table_name : string; range : Attribute_range.t }
  | Key_lookup of { table_name : string; key : (string * Scalar.value) list }
  | Index_scan of {
      table_name : string;
      attribute_name : string;
      value : Scalar.value;
    }
  | Insert of { table_name : string; source : t }
  | Nested_loop_join of { left : t; right : t; predicate : expression }
  | Project of { input : t; items : Projection.t }
  | Relation_literal of { kind : Relation.kind; rows : Scalar.value list list }
  | Relation_type_literal of Relation.kind
  | Row_literal of {
      attribute_values : (Row.attribute_reference * Scalar.value) list;
    }
  | Row_type_literal of Row.kind
  | Tables
  | Type_of of { input : t }
  | Requalify of { input : t; qualifier : string }

and lookup =
  | By_key of (string * Row.attribute_reference) list
  | By_index of {
      attribute_name : string;
      outer_reference : Row.attribute_reference;
    }

and expression = subquery Expression.t
and subquery = { plan : t; runs : runs }
and runs = Once | Once_per_row

(* [row_kind]'s attribute names, comma-separated, for a plan's one-line form. *)
let attribute_names (row_kind : Row.kind) =
  String.concat ", "
    (List.map (fun (attribute : Row.attribute) -> attribute.name) row_kind)

(* A side of a join, for a plan's one-line form. *)
let describe_side = function `Left -> "Left" | `Right -> "Right"

(* How a lookup join finds its rows, for a plan's one-line form. *)
let describe_lookup lookup =
  let describe_match (name, outer_reference) =
    name ^ "=" ^ Row.attribute_reference_to_string outer_reference
  in
  match lookup with
  | By_key key -> "key " ^ String.concat ", " (List.map describe_match key)
  | By_index { attribute_name; outer_reference } ->
      "index " ^ describe_match (attribute_name, outer_reference)

(* Pretty-print [plan] starting at [indent] levels of two-space indentation.
   Each operator emits one header line ([Op] or [Op(arg)]) and recurses into
   its inputs at one more level of indent. The recursion terminates at the
   leaves, such as [Full_scan] and [Key_lookup].

   The function is long because it is one dispatch over the [Physical.t]
   constructors, where each arm is a single [fprintf] tailored to its
   operator's parameters. Splitting per operator would add trivial helpers
   without making any individual line clearer. *)
let rec format_at formatter indent plan =
  let prefix = String.make (indent * 2) ' ' in
  match plan with
  | Create_table { table_name; source; generated_attribute } ->
      Format.fprintf formatter "%sCreate_table(%s%s)@\n" prefix table_name
        (match generated_attribute with
        | None -> ""
        | Some attribute_name -> ", generated=" ^ attribute_name);
      format_at formatter (indent + 1) source
  | Cross_product { left; right } ->
      Format.fprintf formatter "%sCross_product@\n" prefix;
      format_at formatter (indent + 1) left;
      format_at formatter (indent + 1) right
  | Create_index { table_name; attribute_name } ->
      Format.fprintf formatter "%sCreate_index(%s, %s)@\n" prefix table_name
        attribute_name
  | Drop_table { table_name } ->
      Format.fprintf formatter "%sDrop_table(%s)@\n" prefix table_name
  | Filter { input; predicate } ->
      Format.fprintf formatter "%sFilter(%a)@\n" prefix Expression.format
        predicate;
      format_at formatter (indent + 1) input;
      format_subqueries formatter (indent + 1) predicate
  | Full_scan { table_name } ->
      Format.fprintf formatter "%sFull_scan(%s)@\n" prefix table_name
  | Hash_join
      { left; right; left_join_reference; right_join_reference; build_side } ->
      Format.fprintf formatter
        "%sHash_join(left_join=%s, right_join=%s, build_side=%s)@\n" prefix
        (Row.attribute_reference_to_string left_join_reference)
        (Row.attribute_reference_to_string right_join_reference)
        (describe_side build_side);
      format_at formatter (indent + 1) left;
      format_at formatter (indent + 1) right
  | Lookup_join
      {
        outer;
        inner_table_name;
        inner_qualifier;
        inner_predicate;
        lookup;
        inner_position;
      } ->
      let format_inner_qualifier formatter qualifier =
        Format.fprintf formatter ", inner_qualifier=%s" qualifier
      in
      let format_inner_predicate formatter predicate =
        Format.fprintf formatter ", inner_predicate=%a" Expression.format
          predicate
      in
      Format.fprintf formatter
        "%sLookup_join(inner=%s, %s, inner_position=%s%a%a)@\n" prefix
        inner_table_name (describe_lookup lookup)
        (describe_side inner_position)
        (Format.pp_print_option format_inner_qualifier)
        inner_qualifier
        (Format.pp_print_option format_inner_predicate)
        inner_predicate;
      format_at formatter (indent + 1) outer;
      Option.iter (format_subqueries formatter (indent + 1)) inner_predicate
  | Key_range_scan { table_name; range } ->
      Format.fprintf formatter "%sKey_range_scan(%s, %s)@\n" prefix table_name
        (Attribute_range.to_string range)
  | Key_lookup { table_name; key } ->
      let describe_attribute (name, value) =
        name ^ "=" ^ Scalar.to_string value
      in
      Format.fprintf formatter "%sKey_lookup(%s)@\n" prefix
        (String.concat ", " (table_name :: List.map describe_attribute key))
  | Index_scan { table_name; attribute_name; value } ->
      Format.fprintf formatter "%sIndex_scan(%s, %s=%a)@\n" prefix table_name
        attribute_name Scalar.format value
  | Insert { table_name; source } ->
      Format.fprintf formatter "%sInsert(%s)@\n" prefix table_name;
      format_at formatter (indent + 1) source
  | Nested_loop_join { left; right; predicate } ->
      Format.fprintf formatter "%sNested_loop_join(%a)@\n" prefix
        Expression.format predicate;
      format_at formatter (indent + 1) left;
      format_at formatter (indent + 1) right;
      format_subqueries formatter (indent + 1) predicate
  | Project { input; items } ->
      Format.fprintf formatter "%sProject(%a)@\n" prefix Projection.format items;
      format_at formatter (indent + 1) input
  | Relation_literal { kind; rows } ->
      Format.fprintf formatter "%sRelation_literal(attributes=%s, rows=%d)@\n"
        prefix
        (attribute_names kind.row_kind)
        (List.length rows)
  | Relation_type_literal kind ->
      Format.fprintf formatter "%sRelation_type_literal(attributes=%s)@\n"
        prefix
        (attribute_names kind.row_kind)
  | Row_literal { attribute_values } ->
      let format_attribute formatter (reference, value) =
        Format.fprintf formatter "%s=%a"
          (Row.attribute_reference_to_string reference)
          Scalar.format value
      in
      let separator formatter () = Format.pp_print_string formatter ", " in
      Format.fprintf formatter "%sRow_literal(%a)@\n" prefix
        (Format.pp_print_list ~pp_sep:separator format_attribute)
        attribute_values
  | Row_type_literal row_kind ->
      Format.fprintf formatter "%sRow_type_literal(attributes=%s)@\n" prefix
        (attribute_names row_kind)
  | Expression expression ->
      Format.fprintf formatter "%sExpression(%a)@\n" prefix Expression.format
        expression;
      format_subqueries formatter (indent + 1) expression
  | Tables -> Format.fprintf formatter "%sTables@\n" prefix
  | Type_of { input } ->
      Format.fprintf formatter "%sType_of@\n" prefix;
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

(* Look up [table_name] in [find_table] or raise [Invalid_argument]. *)
let lookup_table_kind ~find_table table_name =
  match (find_table table_name : Table_summary.t option) with
  | Some { declaration; _ } -> declaration.kind
  | None ->
      invalid_arg
        (Printf.sprintf "Physical.relation_kind_of: unknown table %S" table_name)

(* [kind] with every qualifier replaced by [qualifier], raising [Invalid_argument] if
   that would give two attributes the same name. *)
let requalify_kind ~qualifier kind =
  match Relation.requalify_kind ~qualifier kind with
  | Ok kind -> kind
  | Error detail ->
      invalid_arg
        (Printf.sprintf "Physical.relation_kind_of: requalify: %s" detail)

let inner_row_kind ~find_table ~inner_table_name ~inner_qualifier =
  let table_kind = lookup_table_kind ~find_table inner_table_name in
  let inner_kind =
    match inner_qualifier with
    | None -> table_kind
    | Some qualifier -> requalify_kind ~qualifier table_kind
  in
  inner_kind.row_kind

let rec relation_kind_of ~find_table (plan : t) : Relation.kind =
  match plan with
  | Create_table _ -> Command_result_kind.create_table
  | Cross_product { left; right }
  | Nested_loop_join { left; right; _ }
  | Hash_join { left; right; _ } ->
      Relation.concatenated_kind (relation_kind_of ~find_table left).row_kind
        (relation_kind_of ~find_table right).row_kind
  | Create_index _ -> Command_result_kind.create_index
  | Drop_table _ -> Command_result_kind.drop_table
  | Filter { input; _ } -> relation_kind_of ~find_table input
  | Full_scan { table_name }
  | Key_range_scan { table_name; range = _ }
  | Key_lookup { table_name; _ }
  | Index_scan { table_name; _ }
  | Insert { table_name; source = _ } ->
      lookup_table_kind ~find_table table_name
  | Lookup_join { outer; inner_table_name; inner_qualifier; inner_position; _ }
    -> (
      let outer_row_kind = (relation_kind_of ~find_table outer).row_kind in
      let inner_row_kind =
        inner_row_kind ~find_table ~inner_table_name ~inner_qualifier
      in
      match inner_position with
      | `Left -> Relation.concatenated_kind inner_row_kind outer_row_kind
      | `Right -> Relation.concatenated_kind outer_row_kind inner_row_kind)
  | Project { input; items } ->
      Projection.result_kind (relation_kind_of ~find_table input) items
  | Relation_literal { kind; rows = _ } -> kind
  | Row_literal _ ->
      (* A row has no relation kind. [term_kind_of] handles a row itself,
         including one wrapped in [Requalify]s, and
         [Typecheck] rejects a row input to every other operator, so no
         plan reaches this arm. *)
      assert false
  | Expression _ ->
      (* A scalar has no relation kind. [term_kind_of] handles a scalar
         itself, and [Typecheck] rejects a scalar input to
         every other operator, so no plan reaches this arm. *)
      assert false
  | Tables -> Command_result_kind.tables
  | Type_of _ | Relation_type_literal _ | Row_type_literal _ ->
      (* These yield a type, not a relation, so they have no relation kind
         of their own. [term_kind_of] handles them itself, and
         [Typecheck] rejects a type input to every other operator, so no
         plan reaches this arm. *)
      assert false
  | Requalify { input; qualifier } ->
      requalify_kind ~qualifier (relation_kind_of ~find_table input)

(* The row kind [plan] yields when it is a row literal, possibly wrapped in
   [Requalify]s, or [None] when [plan] yields something other than a row. *)
let rec row_kind_of (plan : t) : Row.kind option =
  match plan with
  | Row_literal { attribute_values } ->
      Some (Row.kind_of_attribute_values attribute_values)
  | Requalify { input; qualifier } ->
      Option.map
        (fun row_kind ->
          match Row.requalify_kind ~qualifier row_kind with
          | Ok row_kind -> row_kind
          | Error detail ->
              invalid_arg
                (Printf.sprintf "Physical.term_kind_of: requalify: %s" detail))
        (row_kind_of input)
  | Create_index _ | Create_table _ | Cross_product _ | Drop_table _
  | Expression _ | Filter _ | Full_scan _ | Hash_join _ | Lookup_join _
  | Key_range_scan _ | Key_lookup _ | Index_scan _ | Insert _
  | Nested_loop_join _ | Project _ | Relation_literal _
  | Relation_type_literal _ | Row_type_literal _ | Tables | Type_of _ ->
      None

(* The scalar kind of [expression], a whole query that is an expression. An
   [Only]'s kind is its subquery's single attribute's. A [??]'s kind is its
   default's, or its left side's when the default is [none]. *)
let rec expression_kind ~find_table (expression : expression) : Scalar.kind =
  match expression with
  | Literal value -> Scalar.kind_of value
  | Compare _ | And _ | Or _ | Not _ | Exists _ | In _ -> Bool
  | Default { value; default = Literal None } ->
      expression_kind ~find_table value
  | Default { default; _ } -> expression_kind ~find_table default
  | Only { plan; runs = _ } -> (
      match (relation_kind_of ~find_table plan).row_kind with
      | [ attribute ] -> attribute.kind
      (* Typecheck rejects an [only] whose subquery doesn't have exactly one
         attribute. *)
      | _ -> assert false)
  (* Typecheck checks a whole query that is an expression with no rows in
     scope, so no attribute resolves. *)
  | Attribute_reference _ -> assert false

let rec term_kind_of ~find_table (plan : t) : Term.kind =
  match plan with
  | Expression expression -> Scalar (expression_kind ~find_table expression)
  | Type_of { input } -> Kind (term_kind_of ~find_table input)
  | Relation_type_literal kind -> Kind (Relation kind)
  | Row_type_literal row_kind -> Kind (Row row_kind)
  | Create_index _ | Create_table _ | Cross_product _ | Drop_table _ | Filter _
  | Full_scan _ | Hash_join _ | Index_scan _ | Lookup_join _ | Key_range_scan _
  | Key_lookup _ | Insert _ | Nested_loop_join _ | Project _
  | Relation_literal _ | Row_literal _ | Tables | Requalify _ -> (
      match row_kind_of plan with
      | Some row_kind -> Row row_kind
      | None -> Relation (relation_kind_of ~find_table plan))
