(** Surface AST for the relational-algebra language.

    The AST is what {!Parser} produces from a line of input. Each node
    corresponds to something the user typed, and {!Lower} turns it into a
    logical plan.

    Operators are ordinary functions, so the AST has one generic [Call] node
    rather than a node per operator. Which operator a call means, and whether
    its arguments fit, is decided by {!Lower}. Operator syntax, such as a
    comparison or [and], has a node of its own, since it can't be written as a
    call. Grouping parentheses leave no node.

    The AST doesn't separate relations from expressions: [users] is a table in
    [cross(users, orders)] but an attribute in [restrict(orders, users)]. Which
    one a node means depends on where it appears, so {!Lower} decides that too.
*)

open Dovetail_core

(** A parsed query. *)
type t =
  | Name of string  (** A bare name, such as [users]. *)
  | Qualified_name of { qualifier : string; name : string }
      (** A name with a qualifier, such as [users.id]. *)
  | Literal of Scalar.value  (** A constant, such as [42] or ["Bob"]. *)
  | Compare of {
      left : t;
      operator : Expression.comparison_operator;
      right : t;
    }  (** A comparison, such as [id <= 2]. *)
  | And of t * t  (** [left and right]. *)
  | Or of t * t  (** [left or right]. *)
  | Not of t  (** [not operand]. *)
  | In of { value : t; subquery : t }
      (** [value in subquery], as in [author_id in (authors | project id)]. *)
  | Default of { value : t; default : t }
      (** [value ?? default], as in [phone ?? ""]: [value], or [default] when
          [value] is missing. *)
  | Call of { name : string; arguments : argument list }
      (** A function call, such as [cross(users, orders)]. *)
  | Row of attribute_value list
      (** A row literal, such as [{id: 1, name: "Alice"}]: one or more
          attributes, each with a constant value, in the order written. *)
  | Relation of {
      rows : attribute_value list list;
      key : Row.attribute_reference list;
    }
      (** A relation literal with named rows, such as
          [[{id: 1}, {id: 2}] key {id}]: one or more rows, in the order written.
          [key] holds the key's attributes, as in {!Relation_type}. *)
  | Positional_relation of {
      heading : heading_attribute list;
      key : Row.attribute_reference list;
      rows : Scalar.value list list;
    }
      (** A relation literal with a heading and positional rows, such as
          [{id key, name}[(1, "Alice"), (2, "Bob")]]. Each row's values are in
          the heading's order. [key] holds the key's attributes, as in
          {!Relation_type}. *)
  | Row_type of attribute_type list
      (** A row type, such as [{id: int64, name: string}]: one or more
          attributes, each with a type, in the order written. *)
  | Relation_type of {
      attribute_types : attribute_type list;
      key : Row.attribute_reference list;
    }
      (** A relation type, such as [[{id: int64 key, name: string}]]. [key]
          holds the key's attributes, in the order written, and is empty when
          the relation has no key. An attribute marked [key] and a [key {id}]
          after the closing bracket mean the same. *)
  | As of { value : t; name : string }
      (** [value as name], giving [value] a new name, as in
          [project(books, year as published)] or [(users as u)]. Only a call's
          argument or the inside of grouping parentheses can be named this way.
      *)

and argument = { label : string option; value : t }
(** One argument of a call. [label] is [Some "on"] for a named argument written
    [on: value], and [None] for a positional one. *)

and attribute_value = Row.attribute_reference * Scalar.value
(** One attribute of a row literal, with its value. *)

and attribute_type = Row.attribute_reference * Scalar.kind
(** One attribute of a row or relation type, with its type. *)

and heading_attribute = {
  reference : Row.attribute_reference;
  kind : Scalar.kind option;
      (** The attribute's declared type, or [None] when the rows give it. *)
}
(** One attribute of a positional relation literal's heading. *)
