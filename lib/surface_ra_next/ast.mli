(** Surface AST for the redesigned relational-algebra language.

    The AST is what {!Parser} produces from a line of input. Each node
    corresponds to something the user typed, and {!Lower} turns it into a
    logical plan.

    This surface is built alongside the current relational-algebra surface and
    will replace it. For now the language is a single name, which refers to a
    table. *)

(** A parsed query. *)
type t = Name of string  (** A bare name, such as [users]. *)
