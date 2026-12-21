import { Body, Controller, Delete, Get, HttpCode, Param, Post, Query } from '@nestjs/common';
import { z } from 'zod';
import { fileId, id, Me, Parse, piastres, User } from './http';
import { newShipment, ShipmentsService } from './shipments.service';

const lat = z.coerce.number().min(-90).max(90);
const lng = z.coerce.number().min(-180).max(180);
const code = z.string().regex(/^\d{6}$/);
const reason = z.string().trim().min(3).max(1000);

const near = z.object({ lat, lng, km: z.coerce.number().min(1).max(500).default(30) });
const answer = z.object({ accept: z.boolean() });
const offer = z.object({ price: piastres.min(100), etaMinutes: z.number().int().min(1).max(20_160) });
const choose = z.object({ offerId: z.number().int().positive(), price: piastres });
const pickUp = z.object({ code, photo: fileId });
const withCode = z.object({ code });
const point = z.object({ lat, lng });
const refuse = z.object({ goodsAreFine: z.boolean(), reason });
const dispute = z.object({ reason });
const rate = z.object({
  to: z.number().int().positive(), stars: z.number().int().min(1).max(5),
  comment: z.string().trim().max(500).nullable().default(null),
});

@Controller('shipments')
export class ShipmentsController {
  constructor(private readonly s: ShipmentsService) {}

  @Post()
  create(@Me() me: User, @Body(new Parse(newShipment)) b: z.infer<typeof newShipment>) { return this.s.create(me, b); }

  @Get()
  list(@Me() me: User) { return this.s.list(me); }

  @Get('nearby')
  nearby(@Me() me: User, @Query(new Parse(near)) q: z.infer<typeof near>) { return this.s.nearby(me, q); }

  @Get(':id')
  view(@Me() me: User, @Param('id', id) i: number) { return this.s.view(me, i); }

  @Post(':id/answer') @HttpCode(200)
  answer(@Me() me: User, @Param('id', id) i: number, @Body(new Parse(answer)) b: z.infer<typeof answer>) {
    return this.s.answer(me, i, b.accept);
  }

  @Get(':id/offers')
  offers(@Me() me: User, @Param('id', id) i: number) { return this.s.offers(me, i); }

  @Post(':id/offers') @HttpCode(204)
  offer(@Me() me: User, @Param('id', id) i: number, @Body(new Parse(offer)) b: z.infer<typeof offer>) {
    return this.s.offer(me, i, b.price, b.etaMinutes);
  }

  @Delete(':id/offers') @HttpCode(204)
  withdraw(@Me() me: User, @Param('id', id) i: number) { return this.s.withdrawOffer(me, i); }

  @Post(':id/choose') @HttpCode(200)
  choose(@Me() me: User, @Param('id', id) i: number, @Body(new Parse(choose)) b: z.infer<typeof choose>) {
    return this.s.choose(me, i, b.offerId, b.price);
  }

  @Get(':id/code')
  code(@Me() me: User, @Param('id', id) i: number) { return this.s.myCode(me, i, false); }

  @Post(':id/code') @HttpCode(200)
  newCode(@Me() me: User, @Param('id', id) i: number) { return this.s.myCode(me, i, true); }

  @Post(':id/head') @HttpCode(200)
  head(@Me() me: User, @Param('id', id) i: number) { return this.s.head(me, i); }

  @Post(':id/arrive') @HttpCode(200)
  arrive(@Me() me: User, @Param('id', id) i: number) { return this.s.arrive(me, i); }

  @Post(':id/pickup') @HttpCode(200)
  pickUp(@Me() me: User, @Param('id', id) i: number, @Body(new Parse(pickUp)) b: z.infer<typeof pickUp>) {
    return this.s.pickUp(me, i, b.code, b.photo);
  }

  @Post(':id/deliver') @HttpCode(200)
  deliver(@Me() me: User, @Param('id', id) i: number, @Body(new Parse(withCode)) b: z.infer<typeof withCode>) {
    return this.s.deliver(me, i, b.code);
  }

  @Post(':id/returned') @HttpCode(200)
  returned(@Me() me: User, @Param('id', id) i: number, @Body(new Parse(withCode)) b: z.infer<typeof withCode>) {
    return this.s.confirmReturn(me, i, b.code);
  }

  @Post(':id/location') @HttpCode(204)
  locate(@Me() me: User, @Param('id', id) i: number, @Body(new Parse(point)) b: z.infer<typeof point>) {
    return this.s.locate(me, i, b.lat, b.lng);
  }

  @Post(':id/cancel') @HttpCode(200)
  cancel(@Me() me: User, @Param('id', id) i: number) { return this.s.cancel(me, i); }

  @Post(':id/refuse') @HttpCode(200)
  refuse(@Me() me: User, @Param('id', id) i: number, @Body(new Parse(refuse)) b: z.infer<typeof refuse>) {
    return this.s.refuse(me, i, b.goodsAreFine, b.reason);
  }

  @Post(':id/dispute') @HttpCode(200)
  dispute(@Me() me: User, @Param('id', id) i: number, @Body(new Parse(dispute)) b: z.infer<typeof dispute>) {
    return this.s.dispute(me, i, b.reason);
  }

  @Post(':id/ratings') @HttpCode(204)
  rate(@Me() me: User, @Param('id', id) i: number, @Body(new Parse(rate)) b: z.infer<typeof rate>) {
    return this.s.rate(me, i, b.to, b.stars, b.comment);
  }
}
