open Dovetail_core

type t =
  | Insert_attribute_mismatch of {
      table_name : string;
      missing : string list;
      extra : string list;
    }
  | Insert_kind_mismatch of {
      table_name : string;
      attribute_name : string;
      expected : Scalar.kind;
      actual : Scalar.kind;
    }
  | Insert_unexpected_none of {
      table_name : string;
      attribute_name : string;
      expected : Scalar.kind;
    }
  | Insert_repeated_attribute of {
      table_name : string;
      attribute_name : string;
    }
  | Unresolved_attribute of {
      attribute_reference : Row.attribute_reference;
      scope : Row.kind list;
      written_as : string;
    }
  | Compare_present_with_none of {
      written_as : string;
      expression : Logical.t Expression.t;
      kind : Scalar.kind;
    }
  | None_needs_a_type of { written_as : string }
  | Default_for_present_value of {
      written_as : string;
      value : Logical.t Expression.t;
      kind : Scalar.kind;
    }
  | Default_for_none of { written_as : string }
  | Default_kind_mismatch of {
      written_as : string;
      value : Logical.t Expression.t;
      value_kind : Scalar.kind;
      default : Logical.t Expression.t;
      default_kind : Scalar.kind;
    }
  | Row_literal_none_needs_a_type of { attribute_name : string }
  | Compare_kind_mismatch of {
      written_as : string;
      left : Logical.t Expression.t;
      left_kind : Scalar.kind;
      right : Logical.t Expression.t;
      right_kind : Scalar.kind;
    }
  | Boolean_operand_required of {
      written_as : string;
      logical_operator : string;
      operand : Logical.t Expression.t;
      operand_kind : Scalar.kind;
    }
  | Predicate_not_boolean of {
      written_as : string;
      expression : Logical.t Expression.t;
      actual_kind : Scalar.kind;
    }
  | Scan_unknown_table of { written_as : string; table_name : string }
  | Insert_unknown_table of { table_name : string }
  | Insert_table_read_elsewhere of { table_name : string }
  | Drop_table_unknown_table of { table_name : string }
  | Drop_table_used_elsewhere of { table_name : string }
  | Create_table_already_exists of { table_name : string }
  | Create_table_used_elsewhere of { table_name : string }
  | Projection_repeated_attribute of {
      written_as : string;
      attribute_reference : Row.attribute_reference;
    }
  | Projection_unmatched_qualifier of {
      written_as : string;
      qualifier : string;
    }
  | Relation_literal_unexpected_none of {
      row_index : int;
      attribute_name : string;
      expected : Scalar.kind;
    }
  | Relation_literal_kind_mismatch of {
      row_index : int;
      attribute_name : string;
      expected : Scalar.kind;
      actual : Scalar.kind;
    }
  | Relation_literal_unknown_key_attribute of { attribute_name : string }
  | Relation_literal_repeated_key of {
      key : (Row.attribute_reference * Scalar.value) list;
    }
  | Create_table_no_attributes of { table_name : string }
  | Create_table_repeated_attribute of {
      table_name : string;
      attribute_name : string;
    }
  | Create_table_no_key of { table_name : string }
  | Create_table_row_type_source of { table_name : string }
  | Create_table_composite_key of {
      table_name : string;
      attribute_names : string list;
    }
  | Create_table_unsupported_key_kind of {
      table_name : string;
      attribute_name : string;
      kind : Scalar.kind;
    }
  | Create_table_optional_key of {
      table_name : string;
      attribute_name : string;
      kind : Scalar.kind;
    }
  | Create_table_unknown_key_attribute of {
      table_name : string;
      attribute_name : string;
    }
  | Create_table_repeated_key_attribute of {
      table_name : string;
      attribute_name : string;
    }
  | Create_table_unknown_generated_attribute of {
      table_name : string;
      attribute_name : string;
    }
  | Create_table_unsupported_generated_kind of {
      table_name : string;
      attribute_name : string;
      kind : Scalar.kind;
    }
  | Requalify_input_wrong_rung of {
      qualifier : string;
      actual : Plan_kind.rung;
    }
  | Requalify_repeated_attribute of {
      qualifier : string;
      attribute_name : string;
    }
  | Insert_source_wrong_rung of { table_name : string; actual : Plan_kind.rung }
  | Operator_input_wrong_rung of {
      written_as : string;
      actual : Plan_kind.rung;
    }
  | Subquery_wrong_rung of { written_as : string; actual : Plan_kind.rung }
  | Subquery_writes of { written_as : string }
  | Subquery_attribute_count of { written_as : string; count : int }
  | In_kind_mismatch of {
      value : Logical.t Expression.t;
      value_kind : Scalar.kind;
      attribute_name : string;
      attribute_kind : Scalar.kind;
    }
  | Cross_product_shared_attributes of {
      written_as : string;
      attribute_names : string list;
    }
  | Create_table_source_wrong_rung of {
      table_name : string;
      actual : Plan_kind.rung;
    }
  | Ordering_operator_on_unordered_kind of {
      written_as : string;
      comparison_operator : Expression.comparison_operator;
      kind : Scalar.kind;
    }

(* Source-flavoured description of an expression node, used inside the
   renderer for [Boolean_operand_required]: "attribute %S" or "literal %s",
   naming a literal by its kind. Compound arms fall back to a generic
   label. *)
let describe_expression : Logical.t Expression.t -> string = function
  | Attribute_reference reference ->
      Printf.sprintf "attribute %S"
        (Row.attribute_reference_to_string reference)
  | Literal Scalar.None -> "`none`"
  | Literal value ->
      Printf.sprintf "literal %s" (Scalar.kind_to_string (Scalar.kind_of value))
  | Compare _ -> "comparison expression"
  | And _ -> "`and` expression"
  | Or _ -> "`or` expression"
  | Not _ -> "`not` expression"
  | Exists _ -> "`exists` expression"
  | In _ -> "`in` expression"
  | Only _ -> "`only` expression"
  | Default _ -> "`??` expression"

(* Render a comparison operator the way it appears in source. *)
let render_comparison_operator : Expression.comparison_operator -> string =
  function
  | Equal -> "="
  | Not_equal -> "<>"
  | Less -> "<"
  | Less_equal -> "<="
  | Greater -> ">"
  | Greater_equal -> ">="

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
  | Optional _ -> "; give a default with `??` first"
  | Int64 | String | Bool | Uuid -> ""

let render = function
  | Insert_attribute_mismatch { table_name; missing; extra } ->
      let describe label names =
        if names = [] then []
        else
          [
            Printf.sprintf "%s attribute(s): %s" label
              (String.concat ", " (List.map (Printf.sprintf "%S") names));
          ]
      in
      let halves = describe "missing" missing @ describe "unknown" extra in
      Printf.sprintf "insert: into %S: %s" table_name
        (String.concat "; " halves)
  | Insert_kind_mismatch { table_name; attribute_name; expected; actual } ->
      Printf.sprintf "insert: into %S: attribute %S expects %s, got %s"
        table_name attribute_name
        (Scalar.kind_to_string expected)
        (Scalar.kind_to_string actual)
  | Insert_unexpected_none { table_name; attribute_name; expected } ->
      Printf.sprintf "insert: into %S: attribute %S expects %s, got `none`"
        table_name attribute_name
        (Scalar.kind_to_string expected)
  | Insert_repeated_attribute { table_name; attribute_name } ->
      Printf.sprintf
        "insert: into %S: two attributes named %S; project or rename one"
        table_name attribute_name
  | Unresolved_attribute { attribute_reference; scope; written_as } ->
      let detail =
        match Row.find_in_scope scope attribute_reference with
        | Error message -> message
        (* Constructed only when resolution failed, so the lookup must
           fail the same way at render time. *)
        | Ok _ -> assert false
      in
      Printf.sprintf "%s: %s" written_as detail
  | Compare_present_with_none { written_as; expression; kind } ->
      Format.asprintf
        "%s: `%a` is %s, which is never `none`, so comparing it with `none` is \
         always false"
        written_as Expression.format expression
        (Scalar.kind_to_string kind)
  | None_needs_a_type { written_as } ->
      Printf.sprintf
        "%s: `none` has no type here; compare it with an optional attribute, \
         or insert it into one"
        written_as
  | Default_for_present_value { written_as; value; kind } ->
      Format.asprintf
        "%s: `%a` is %s, which is never `none`, so its default is never used"
        written_as Expression.format value
        (Scalar.kind_to_string kind)
  | Default_for_none { written_as } ->
      Printf.sprintf
        "%s: the left side of `??` is `none`, so the default is always used; \
         write the default on its own"
        written_as
  | Default_kind_mismatch
      { written_as; value; value_kind; default; default_kind } ->
      Format.asprintf "%s: can't use `%a` (%s) as a default for `%a` (%s)"
        written_as Expression.format default
        (Scalar.kind_to_string default_kind)
        Expression.format value
        (Scalar.kind_to_string value_kind)
  | Row_literal_none_needs_a_type { attribute_name } ->
      Printf.sprintf
        "row literal: %S is `none`, which has no type here; a row literal \
         gives `none` a type only when it's inserted into a table"
        attribute_name
  | Compare_kind_mismatch { written_as; left; left_kind; right; right_kind } ->
      Format.asprintf "%s: can't compare `%a` (%s) with `%a` (%s)" written_as
        Expression.format left
        (Scalar.kind_to_string left_kind)
        Expression.format right
        (Scalar.kind_to_string right_kind)
  | Boolean_operand_required
      { written_as; logical_operator; operand; operand_kind } ->
      let required =
        if logical_operator = "not" then "a bool operand" else "bool operands"
      in
      Printf.sprintf "%s: `%s` requires %s: %s is %s%s" written_as
        logical_operator required
        (describe_expression operand)
        (Scalar.kind_to_string operand_kind)
        (default_hint operand_kind)
  | Predicate_not_boolean { written_as; expression; actual_kind } ->
      Format.asprintf "%s: expected a bool, got `%a` (%s)%s" written_as
        Expression.format expression
        (Scalar.kind_to_string actual_kind)
        (default_hint actual_kind)
  | Scan_unknown_table { written_as; table_name } ->
      Printf.sprintf "%s: unknown table %S" written_as table_name
  | Insert_unknown_table { table_name } ->
      Printf.sprintf "insert: into %S: unknown table" table_name
  | Insert_table_read_elsewhere { table_name } ->
      Printf.sprintf "insert: into %S: the rest of the query can't read %S"
        table_name table_name
  | Drop_table_unknown_table { table_name } ->
      Printf.sprintf "drop: %S: unknown table" table_name
  | Drop_table_used_elsewhere { table_name } ->
      Printf.sprintf "drop: %S: the rest of the query can't use %S" table_name
        table_name
  | Create_table_already_exists { table_name } ->
      Printf.sprintf "create: %S: table already exists" table_name
  | Create_table_used_elsewhere { table_name } ->
      Printf.sprintf "create: %S: the rest of the query can't use %S" table_name
        table_name
  | Projection_repeated_attribute { written_as; attribute_reference } ->
      Printf.sprintf "%s: attribute %S appears twice" written_as
        (Row.attribute_reference_to_string attribute_reference)
  | Projection_unmatched_qualifier { written_as; qualifier } ->
      Printf.sprintf "%s: `%s.*` matches no attribute" written_as qualifier
  | Relation_literal_unexpected_none { row_index; attribute_name; expected } ->
      Printf.sprintf
        "relation literal: row %d: attribute %S expects %s, got `none`"
        row_index attribute_name
        (Scalar.kind_to_string expected)
  | Relation_literal_kind_mismatch
      { row_index; attribute_name; expected; actual } ->
      Printf.sprintf "relation literal: row %d: attribute %S expects %s, got %s"
        row_index attribute_name
        (Scalar.kind_to_string expected)
        (Scalar.kind_to_string actual)
  | Relation_literal_unknown_key_attribute { attribute_name } ->
      Printf.sprintf "relation literal: unknown key attribute %S" attribute_name
  | Relation_literal_repeated_key { key } ->
      let describe_key_reference (reference, value) =
        Row.attribute_reference_to_string reference
        ^ " = " ^ Scalar.to_string value
      in
      Printf.sprintf "relation literal: more than one row has %s"
        (String.concat ", " (List.map describe_key_reference key))
  | Create_table_no_attributes { table_name } ->
      Printf.sprintf "create: %S: attribute list is empty" table_name
  | Create_table_repeated_attribute { table_name; attribute_name } ->
      Printf.sprintf
        "create: %S: two attributes named %S; project or rename one" table_name
        attribute_name
  | Create_table_no_key { table_name } ->
      Printf.sprintf "create: %S: the type has no key; mark one attribute `key`"
        table_name
  | Create_table_row_type_source { table_name } ->
      Printf.sprintf
        "create: %S: expected a relation type, got a row type; wrap it in `[ ]`"
        table_name
  | Create_table_composite_key { table_name; attribute_names } ->
      Printf.sprintf
        "create: %S: the key is %s; only a key of one attribute is supported"
        table_name
        (String.concat ", " (List.map (Printf.sprintf "%S") attribute_names))
  | Create_table_unsupported_key_kind { table_name; attribute_name; kind } ->
      Printf.sprintf
        "create: %S: key %S is %s; only an int64 or uuid key is supported"
        table_name attribute_name
        (Scalar.kind_to_string kind)
  | Create_table_optional_key { table_name; attribute_name; kind } ->
      Printf.sprintf "create: %S: key %S is %s; a stored key can't be optional"
        table_name attribute_name
        (Scalar.kind_to_string kind)
  | Create_table_unknown_key_attribute { table_name; attribute_name } ->
      Printf.sprintf "create: %S: unknown key attribute %S" table_name
        attribute_name
  | Create_table_repeated_key_attribute { table_name; attribute_name } ->
      Printf.sprintf "create: %S: key attribute %S appears twice" table_name
        attribute_name
  | Create_table_unknown_generated_attribute { table_name; attribute_name } ->
      Printf.sprintf "create: %S: unknown attribute %S to generate" table_name
        attribute_name
  | Create_table_unsupported_generated_kind { table_name; attribute_name; kind }
    ->
      Printf.sprintf
        "create: %S: can't generate %S: it's %s, and only a uuid can be \
         generated"
        table_name attribute_name
        (Scalar.kind_to_string kind)
  | Requalify_input_wrong_rung { qualifier; actual } ->
      Printf.sprintf "%s: expected a relation or row, got %s"
        (requalify_prefix qualifier)
        (render_rung actual)
  | Requalify_repeated_attribute { qualifier; attribute_name } ->
      Printf.sprintf "%s: two attributes named %S; project or rename one"
        (requalify_prefix qualifier)
        attribute_name
  | Insert_source_wrong_rung { table_name; actual } ->
      Printf.sprintf "insert: into %S: expected a relation or row, got %s"
        table_name (render_rung actual)
  | Operator_input_wrong_rung { written_as; actual } ->
      written_as ^ ": " ^ render_relation_expected actual
  | Subquery_wrong_rung { written_as; actual } ->
      written_as ^ ": " ^ render_relation_expected actual
  | Subquery_writes { written_as } ->
      Printf.sprintf "%s: a subquery can't insert, create or drop" written_as
  | Subquery_attribute_count { written_as; count } ->
      Printf.sprintf "%s: expected a subquery with one attribute, got %d"
        written_as count
  | In_kind_mismatch { value; value_kind; attribute_name; attribute_kind } ->
      Format.asprintf "in: can't look for `%a` (%s) among %S (%s)"
        Expression.format value
        (Scalar.kind_to_string value_kind)
        attribute_name
        (Scalar.kind_to_string attribute_kind)
  | Cross_product_shared_attributes { written_as; attribute_names } ->
      Printf.sprintf
        "%s: both sides have %s; use `as` to give one side another qualifier"
        written_as
        (String.concat ", " (List.map (Printf.sprintf "%S") attribute_names))
  | Create_table_source_wrong_rung { table_name; actual } ->
      Printf.sprintf "create: %S: %s" table_name
        (render_relation_expected actual)
  | Ordering_operator_on_unordered_kind
      { written_as; comparison_operator; kind } ->
      Printf.sprintf "%s: ordering operator `%s` is not defined for %s%s"
        written_as
        (render_comparison_operator comparison_operator)
        (Scalar.kind_to_string kind)
        (default_hint kind)
