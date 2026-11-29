(** Surface AST for the redesigned relational-algebra language.

    The AST is what {!Parser} produces from a line of input. Each node
    corresponds to something the user typed, and {!Lower} turns it into a
    logical plan.

    Operators are ordinary functions, so the AST has one generic [Call] node
    rather than a node per operator. Which operator a call means, and whether
    its arguments fit, is decided by {!Lower}.

    This surface is built alongside the current relational-algebra surface and
    will replace it. *)

(** A parsed query. *)
type t =
  | Name of string  (** A bare name, such as [users]. *)
  | Call of { name : string; arguments : argument list }
      (** A function call, such as [cross(users, orders)]. *)

and argument = { label : string option; value : t }
(** One argument of a call. [label] is [Some "on"] for a named argument written
    [on: value], and [None] for a positional one. *)
