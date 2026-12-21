/** Pure money rules. Every amount is a whole number of piastres. */
export type FeePayer = 'buyer' | 'seller' | 'split';

export interface Terms {
  goods: number;
  fee: number;
  /** What the buyer pays, and so what is held. */
  buyerTotal: number;
  sellerFee: number;
  commission: number;
  /** What the carrier gets if the shipment is cancelled after they set off. */
  cancelFee: number;
}

export interface Post {
  account: 'provider' | 'escrow' | 'user' | 'revenue';
  owner: number | null;
  amount: number;
}

const percent = (amount: number, bps: number) =>
  Number((BigInt(amount) * BigInt(bps)) / 10_000n);

export function sellerShare(fee: number, payer: FeePayer): number {
  if (payer === 'buyer') return 0;
  return payer === 'seller' ? fee : Math.floor(fee / 2);
}

export function makeTerms(
  goods: number, fee: number, payer: FeePayer,
  rates: { commissionBps: number; cancelBps: number },
): Terms {
  const sellerFee = sellerShare(fee, payer);
  return {
    goods, fee, sellerFee,
    buyerTotal: goods + fee - sellerFee,
    commission: percent(fee, rates.commissionBps),
    cancelFee: percent(fee, rates.cancelBps),
  };
}

interface Parties { shipment: number; buyer: number; seller: number; carrier: number }

/** How held money leaves escrow. `refund` goes back to the buyer's card or wallet. */
export interface Settlement { refund: number; posts: Post[] }

const settle = (t: Terms, p: Parties, refund: number, posts: Post[]): Settlement => ({
  refund,
  posts: [
    { account: 'escrow' as const, owner: p.shipment, amount: -t.buyerTotal },
    { account: 'provider' as const, owner: null, amount: refund },
    ...posts,
  ].filter((x) => x.amount !== 0),
});

const user = (owner: number, amount: number): Post => ({ account: 'user', owner, amount });
const earned = (t: Terms, p: Parties): Post[] => [
  user(p.carrier, t.fee - t.commission),
  { account: 'revenue', owner: null, amount: t.commission },
];

export const delivered = (t: Terms, p: Parties) =>
  settle(t, p, 0, [user(p.seller, t.goods - t.sellerFee), ...earned(t, p)]);

export const refundedInFull = (t: Terms, p: Parties) => settle(t, p, t.buyerTotal, []);

/** Cancelled while the carrier is on the way to pick up. The one at fault pays. */
export const cancelledOnTheWay = (t: Terms, p: Parties, by: 'buyer' | 'seller') =>
  by === 'buyer'
    ? settle(t, p, t.buyerTotal - t.cancelFee, [user(p.carrier, t.cancelFee)])
    : settle(t, p, t.buyerTotal, [user(p.seller, -t.cancelFee), user(p.carrier, t.cancelFee)]);

/** Goods are back with the seller. The one at fault pays the whole fee. */
export const returned = (t: Terms, p: Parties, fault: 'buyer' | 'seller') =>
  fault === 'buyer'
    ? settle(t, p, t.buyerTotal - t.fee, earned(t, p))
    : settle(t, p, t.buyerTotal, [user(p.seller, -t.fee), ...earned(t, p)]);
