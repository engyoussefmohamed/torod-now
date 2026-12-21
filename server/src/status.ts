export const moves = {
  awaiting_approval: ['open', 'cancelled', 'expired'],
  open: ['awaiting_payment', 'cancelled', 'expired'],
  awaiting_payment: ['open', 'funded', 'cancelled'],
  funded: ['heading_to_pickup', 'cancelled', 'disputed'],
  heading_to_pickup: ['in_transit', 'cancelled', 'disputed'],
  in_transit: ['at_receiver', 'disputed'],
  at_receiver: ['delivered', 'returning', 'disputed'],
  returning: ['returned', 'disputed'],
  disputed: ['delivered', 'returning', 'resolved'],
  delivered: [],
  returned: [],
  resolved: [],
  cancelled: [],
  expired: [],
} as const satisfies Record<string, readonly string[]>;

export type Status = keyof typeof moves;

export const canMove = (from: Status, to: Status) =>
  (moves[from] as readonly string[]).includes(to);
