(** Surface AST for the SQL query language.

    The AST is the structure produced by the {!Parser} from a textual SQL
    statement. It mirrors the surface syntax: every node corresponds to
    something the user typed, and nothing more. {!Lower} converts the AST into a
    logical plan, where the operators take their meaning from relational algebra
    rather than SQL keywords.

    This is the SQL surface's own AST, kept deliberately separate from the
    relational-algebra surface's AST. The two surfaces share [core], [plan] and
    the parsing pieces in [surface_parsing], but no syntax tree: the structural
    overlap with the RA surface's expression sublanguage is duplicated rather
    than shared until a third surface or real drift makes extraction pay. *)

open Dovetail_core

(** A WHERE predicate. The grammar mirrors the relational-algebra surface's
    expression sublanguage: a comparison between two operands, the boolean
    connectives [AND] / [OR] / [NOT], and atoms that are literals or column
    references. A column reference is bare, as in [id], or qualified, as in
    [users.id]. A boolean column or [TRUE] / [FALSE] stands alone as a
    predicate; the kind check (predicate position must be boolean) happens at
    the logical layer, not here. *)
type expression =
  | Literal of Scalar.value
  | Column of Row.attribute_reference
  | Compare of {
      left : expression;
      operator : Expression.comparison_operator;
      right : expression;
    }
  | And of expression * expression
  | Or of expression * expression
  | Not of expression

(** One item in a select list. *)
type select_item =
  | Named_column of { column : Row.attribute_reference; alias : string option }
      (** [name], or [name customer] or [name AS customer] with an alias. The
          column is bare or qualified. An aliased column takes the alias as its
          name in the result, keeping its qualifier. *)
  | Every_column_of of string
      (** [users.*]: every column with the qualifier [users], in the order the
          FROM relation has them. Which columns those are depends on the
          catalog, so they're worked out in the plan, not here. *)

type select_list =
  | All
      (** The [*] select list: keep every column of the FROM relation, in its
          natural order. *)
  | Columns of select_item list
      (** A [a, b, c] select list: keep the named columns, in the order written.
          The list is non-empty. *)

type from_item = { table_name : string; alias : string option }
(** One table in [FROM]: [users], or [users u] or [users AS u] with an alias. An
    aliased table's columns are qualified by the alias rather than the table's
    name, so the same table can appear twice. *)

(** One entry in a [FROM] list: a table, or tables joined with [JOIN] or
    [CROSS JOIN]. Joins chain to the left, so [a JOIN b ON p JOIN c ON q] is [a]
    joined with [b], then with [c]. *)
type table_reference =
  | Table of from_item
  | Join of {
      left : table_reference;
      right : from_item;
      condition : expression;
    }  (** [left JOIN right ON condition], also written [INNER JOIN]. *)
  | Cross_join of { left : table_reference; right : from_item }
      (** [left CROSS JOIN right]. *)

type t =
  | Select of {
      select_list : select_list;
      from : table_reference list;
      where : expression option;
    }
      (** [Select { select_list; from; where }] is the surface form
          [SELECT <select_list> FROM <from> [WHERE <where>]]. [from] is the
          comma-separated entries as written, in order, and is never empty.
          [where] is [None] when no WHERE clause is present. *)
