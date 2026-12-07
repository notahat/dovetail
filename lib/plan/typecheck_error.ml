open Dovetail_core

type t =
  | Insert_column_mismatch of {
      table_name : string;
      missing : string list;
      extra : string list;
    }
  | Insert_kind_mismatch of {
      table_name : string;
      column : string;
      expected : Scalar.kind;
      actual : Scalar.kind;
    }
  | Insert_unexpected_none of {
      table_name : string;
      column : string;
      expected : Scalar.kind;
    }
  | Insert_repeated_column of { table_name : string; column : string }
  | Unresolved_column of {
      column_reference : Row.column_reference;
      scope : Row.kind list;
      operator : string;
    }
  | Compare_present_with_none of {
      operator : string;
      expression : Logical.t Expression.t;
      kind : Scalar.kind;
    }
  | None_needs_a_type of { operator : string }
  | Default_for_present_value of {
      operator : string;
      value : Logical.t Expression.t;
      kind : Scalar.kind;
    }
  | Default_for_none of { operator : string }
  | Default_kind_mismatch of {
      operator : string;
      value : Logical.t Expression.t;
      value_kind : Scalar.kind;
      default : Logical.t Expression.t;
      default_kind : Scalar.kind;
    }
  | Row_literal_none_needs_a_type of { column : string }
  | Compare_kind_mismatch of {
      operator : string;
      left : Logical.t Expression.t;
      left_kind : Scalar.kind;
      right : Logical.t Expression.t;
      right_kind : Scalar.kind;
    }
  | Boolean_operand_required of {
      operator : string;
      logical_operator : string;
      operand : Logical.t Expression.t;
      operand_kind : Scalar.kind;
    }
  | Predicate_not_boolean of {
      operator : string;
      expression : Logical.t Expression.t;
      actual_kind : Scalar.kind;
    }
  | Scan_unknown_table of { operator : string; table_name : string }
  | Insert_unknown_table of { table_name : string }
  | Drop_table_unknown of { table_name : string }
  | Create_table_already_exists of { table_name : string }
  | Projection_repeated_column of {
      operator : string;
      column_reference : Row.column_reference;
    }
  | Projection_unmatched_qualifier of { operator : string; qualifier : string }
  | Relation_literal_unexpected_none of {
      row_index : int;
      column : string;
      expected : Scalar.kind;
    }
  | Relation_literal_kind_mismatch of {
      row_index : int;
      column : string;
      expected : Scalar.kind;
      actual : Scalar.kind;
    }
  | Relation_literal_unknown_key_column of { column : string }
  | Relation_literal_repeated_key of {
      key : (Row.column_reference * Scalar.value) list;
    }
  | Create_table_no_fields of { table_name : string }
  | Create_table_repeated_column of { table_name : string; column : string }
  | Create_table_no_key of { table_name : string }
  | Create_table_row_type_source of { table_name : string }
  | Create_table_composite_key of { table_name : string; columns : string list }
  | Create_table_unsupported_key_kind of {
      table_name : string;
      column : string;
      kind : Scalar.kind;
    }
  | Create_table_optional_key of {
      table_name : string;
      column : string;
      kind : Scalar.kind;
    }
  | Create_table_unknown_key_column of { table_name : string; column : string }
  | Create_table_repeated_key_column of { table_name : string; column : string }
  | Requalify_input_wrong_rung of {
      qualifier : string;
      actual : Plan_kind.rung;
    }
  | Requalify_repeated_column of { qualifier : string; column : string }
  | Insert_source_wrong_rung of { table_name : string; actual : Plan_kind.rung }
  | Restrict_input_wrong_rung of { operator : string; actual : Plan_kind.rung }
  | Project_input_wrong_rung of { operator : string; actual : Plan_kind.rung }
  | Subquery_wrong_rung of { function_name : string; actual : Plan_kind.rung }
  | Subquery_writes of { function_name : string }
  | Subquery_attribute_count of { function_name : string; count : int }
  | In_kind_mismatch of {
      value : Logical.t Expression.t;
      value_kind : Scalar.kind;
      attribute : string;
      attribute_kind : Scalar.kind;
    }
  | Cross_product_input_wrong_rung of {
      operator : string;
      actual : Plan_kind.rung;
    }
  | Cross_product_shared_columns of { operator : string; columns : string list }
  | Create_table_source_wrong_rung of {
      table_name : string;
      actual : Plan_kind.rung;
    }
  | Ordering_operator_on_unordered_kind of {
      operator : string;
      comparison_operator : Expression.comparison_operator;
      kind : Scalar.kind;
    }

(* Source-flavoured description of an expression node, used inside the
   renderer for [Boolean_operand_required]: "attribute %S" or "literal %s",
   naming a literal by its kind. Compound arms fall back to a generic
   label. *)
let describe_expression : Logical.t Expression.t -> string = function
  | Column reference ->
      Printf.sprintf "attribute %S" (Row.format_column_reference reference)
  | Literal Scalar.None -> "none"
  | Literal value ->
      Printf.sprintf "literal %s" (Scalar.kind_to_string (Scalar.kind_of value))
  | Compare _ -> "comparison expression"
  | And _ -> "and expression"
  | Or _ -> "or expression"
  | Not _ -> "not expression"
  | Exists _ -> "exists expression"
  | In _ -> "in expression"
  | Only _ -> "only expression"
  | Default _ -> "?? expression"

(* Render a comparison operator the way it appears in source. *)
let render_comparison_operator : Expression.comparison_operator -> string =
  function
  | Equal -> "="
  | NotEqual -> "<>"
  | Less -> "<"
  | LessEqual -> "<="
  | Greater -> ">"
  | GreaterEqual -> ">="

(* [rung] with its article, as in "got a row". *)
let render_rung : Plan_kind.rung -> string = function
  | Scalar -> "a scalar"
  | Row -> "a row"
  | Relation -> "a relation"
  | Kind -> "a type"

(* Says that [actual] was found where only a relation will do, for an error
   to put its prefix in front of. A row gets a hint, since brackets make it
   into a relation. *)
let render_relation_expected (actual : Plan_kind.rung) =
  let hint =
    match actual with
    | Row -> "; wrap it in `[ ]` to make a one-row relation"
    | Scalar | Relation | Kind -> ""
  in
  Printf.sprintf "expected a relation, got %s%s" (render_rung actual) hint

(* The prefix for a [Requalify] error, naming what the user wrote: [as] and
   the new qualifier. *)
let requalify_prefix qualifier = Printf.sprintf "as: %S" qualifier

(* A hint, to follow an error about a value of kind [kind], that a default
   would turn an optional value into one the error doesn't apply to. Empty
   for a kind that isn't optional. *)
let default_hint : Scalar.kind -> string = function
  | Optional _ -> "; give a default with ?? first"
  | Int64 | String | Bool -> ""

let render = function
  | Insert_column_mismatch { table_name; missing; extra } ->
      let halves =
        (if missing = [] then []
         else
           [
             Printf.sprintf "missing attribute(s): %s"
               (String.concat ", " missing);
           ])
        @
        if extra = [] then []
        else
          [
            Printf.sprintf "unknown attribute(s): %s" (String.concat ", " extra);
          ]
      in
      Printf.sprintf "insert: into %S: %s" table_name
        (String.concat "; " halves)
  | Insert_kind_mismatch { table_name; column; expected; actual } ->
      Printf.sprintf "insert: into %S: attribute %S expects %s, got %s"
        table_name column
        (Scalar.kind_to_string expected)
        (Scalar.kind_to_string actual)
  | Insert_unexpected_none { table_name; column; expected } ->
      Printf.sprintf "insert: into %S: attribute %S expects %s, got none"
        table_name column
        (Scalar.kind_to_string expected)
  | Insert_repeated_column { table_name; column } ->
      Printf.sprintf
        "insert: into %S: two attributes named %S; project or rename one"
        table_name column
  | Unresolved_column { column_reference; scope; operator } ->
      let detail =
        match Row.find_in_scope scope column_reference with
        | Error message -> message
        (* Constructed only when resolution failed, so the lookup must
           fail the same way at render time. *)
        | Ok _ -> assert false
      in
      Printf.sprintf "%s: %s" operator detail
  | Compare_present_with_none { operator; expression; kind } ->
      Format.asprintf
        "%s: %a is %s, which is never none, so comparing it with none is \
         always false"
        operator Expression.format expression
        (Scalar.kind_to_string kind)
  | None_needs_a_type { operator } ->
      Printf.sprintf
        "%s: none has no type here; compare it with an optional attribute, or \
         insert it into one"
        operator
  | Default_for_present_value { operator; value; kind } ->
      Format.asprintf
        "%s: %a is %s, which is never none, so its default is never used"
        operator Expression.format value
        (Scalar.kind_to_string kind)
  | Default_for_none { operator } ->
      Printf.sprintf
        "%s: the left side of ?? is none, so the default is always used; write \
         the default on its own"
        operator
  | Default_kind_mismatch { operator; value; value_kind; default; default_kind }
    ->
      Format.asprintf "%s: can't use %a (%s) as a default for %a (%s)" operator
        Expression.format default
        (Scalar.kind_to_string default_kind)
        Expression.format value
        (Scalar.kind_to_string value_kind)
  | Row_literal_none_needs_a_type { column } ->
      Printf.sprintf
        "row literal: %s is none, which has no type here; a row literal gives \
         none a type only when it's inserted into a table"
        column
  | Compare_kind_mismatch { operator; left; left_kind; right; right_kind } ->
      Format.asprintf "%s: can't compare %a (%s) with %a (%s)" operator
        Expression.format left
        (Scalar.kind_to_string left_kind)
        Expression.format right
        (Scalar.kind_to_string right_kind)
  | Boolean_operand_required
      { operator; logical_operator; operand; operand_kind } ->
      let operand_description = describe_expression operand in
      let operand_kind_name = Scalar.kind_to_string operand_kind in
      if logical_operator = "not" then
        Printf.sprintf "%s: %s requires a bool operand: %s is %s%s" operator
          logical_operator operand_description operand_kind_name
          (default_hint operand_kind)
      else
        Printf.sprintf "%s: %s requires bool operands: %s is %s%s" operator
          logical_operator operand_description operand_kind_name
          (default_hint operand_kind)
  | Predicate_not_boolean { operator; expression = _; actual_kind } ->
      Printf.sprintf "%s: predicate position requires bool, got %s%s" operator
        (Scalar.kind_to_string actual_kind)
        (default_hint actual_kind)
  | Scan_unknown_table { operator; table_name } ->
      Printf.sprintf "%s: unknown table %S" operator table_name
  | Insert_unknown_table { table_name } ->
      Printf.sprintf "insert: into %S: unknown table" table_name
  | Drop_table_unknown { table_name } ->
      Printf.sprintf "drop: %S: no such table" table_name
  | Create_table_already_exists { table_name } ->
      Printf.sprintf "create: %S: table already exists" table_name
  | Projection_repeated_column { operator; column_reference } ->
      Printf.sprintf "%s: duplicate attribute %S" operator
        (Row.format_column_reference column_reference)
  | Projection_unmatched_qualifier { operator; qualifier } ->
      Printf.sprintf "%s: %s.* matches no attribute" operator qualifier
  | Relation_literal_unexpected_none { row_index; column; expected } ->
      Printf.sprintf
        "relation literal: row %d: attribute %S expects %s, got none" row_index
        column
        (Scalar.kind_to_string expected)
  | Relation_literal_kind_mismatch { row_index; column; expected; actual } ->
      Printf.sprintf "relation literal: row %d: attribute %S expects %s, got %s"
        row_index column
        (Scalar.kind_to_string expected)
        (Scalar.kind_to_string actual)
  | Relation_literal_unknown_key_column { column } ->
      Printf.sprintf "relation literal: key attribute %S is not in the type"
        column
  | Relation_literal_repeated_key { key } ->
      let describe_key_column (column, value) =
        Row.format_column_reference column ^ " = " ^ Scalar.to_string value
      in
      Printf.sprintf "relation literal: more than one row has %s"
        (String.concat ", " (List.map describe_key_column key))
  | Create_table_no_fields { table_name } ->
      Printf.sprintf "create: %S: attribute list is empty" table_name
  | Create_table_repeated_column { table_name; column } ->
      Printf.sprintf
        "create: %S: two attributes named %S; project or rename one" table_name
        column
  | Create_table_no_key { table_name } ->
      Printf.sprintf "create: %S: the type has no key; mark one attribute `key`"
        table_name
  | Create_table_row_type_source { table_name } ->
      Printf.sprintf
        "create: %S: expected a relation type, got a row type; wrap it in `[ ]`"
        table_name
  | Create_table_composite_key { table_name; columns } ->
      Printf.sprintf
        "create: %S: the key is %s; only a key of one attribute is supported"
        table_name
        (String.concat ", " columns)
  | Create_table_unsupported_key_kind { table_name; column; kind } ->
      Printf.sprintf "create: %S: key %s is %s; only an int64 key is supported"
        table_name column
        (Scalar.kind_to_string kind)
  | Create_table_optional_key { table_name; column; kind } ->
      Printf.sprintf "create: %S: key %s is %s; a stored key can't be optional"
        table_name column
        (Scalar.kind_to_string kind)
  | Create_table_unknown_key_column { table_name; column } ->
      Printf.sprintf
        "create: %S: primary key attribute %S not in attribute list" table_name
        column
  | Create_table_repeated_key_column { table_name; column } ->
      Printf.sprintf "create: %S: primary key attribute %S appears twice"
        table_name column
  | Requalify_input_wrong_rung { qualifier; actual } ->
      Printf.sprintf "%s: expected a relation or row, got %s"
        (requalify_prefix qualifier)
        (render_rung actual)
  | Requalify_repeated_column { qualifier; column } ->
      Printf.sprintf "%s: two attributes named %S; project or rename one"
        (requalify_prefix qualifier)
        column
  | Insert_source_wrong_rung { table_name; actual } ->
      Printf.sprintf "insert: into %S: expected a relation or row, got %s"
        table_name (render_rung actual)
  | Restrict_input_wrong_rung { operator; actual }
  | Project_input_wrong_rung { operator; actual }
  | Cross_product_input_wrong_rung { operator; actual } ->
      operator ^ ": " ^ render_relation_expected actual
  | Subquery_wrong_rung { function_name; actual } ->
      function_name ^ ": " ^ render_relation_expected actual
  | Subquery_writes { function_name } ->
      Printf.sprintf "%s: a subquery can't insert, create or drop" function_name
  | Subquery_attribute_count { function_name; count } ->
      Printf.sprintf "%s: expected a subquery with one attribute, got %d"
        function_name count
  | In_kind_mismatch { value; value_kind; attribute; attribute_kind } ->
      Format.asprintf "in: can't look for %a (%s) among %s (%s)"
        Expression.format value
        (Scalar.kind_to_string value_kind)
        attribute
        (Scalar.kind_to_string attribute_kind)
  | Cross_product_shared_columns { operator; columns } ->
      Printf.sprintf
        "%s: both sides have %s; use `as` to give one side another qualifier"
        operator
        (String.concat ", " (List.map (Printf.sprintf "%S") columns))
  | Create_table_source_wrong_rung { table_name; actual } ->
      Printf.sprintf "create: %S: %s" table_name
        (render_relation_expected actual)
  | Ordering_operator_on_unordered_kind { operator; comparison_operator; kind }
    ->
      Printf.sprintf "%s: ordering operator %s is not defined for %s%s" operator
        (render_comparison_operator comparison_operator)
        (Scalar.kind_to_string kind)
        (default_hint kind)
