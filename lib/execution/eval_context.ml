open Dovetail_core
module Storage = Dovetail_storage

type 'perm t = {
  environment : Storage.Engine.environment;
  transaction : 'perm Storage.Engine.transaction;
  enclosing : Row.t list;
  work_counts : Work_counts.t;
}
  constraint 'perm = [< `Read | `Write ]
