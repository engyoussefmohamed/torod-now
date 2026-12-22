import 'package:material_ui/material_ui.dart';
import 'package:torod_core/torod_core.dart';

extension CategoryIcon on GoodsCategory {
  IconData get icon => switch (this) {
    GoodsCategory.parcel => Icons.inventory_2_outlined,
    GoodsCategory.furniture => Icons.chair_outlined,
    GoodsCategory.goods => Icons.storefront_outlined,
    GoodsCategory.building => Icons.construction_outlined,
    GoodsCategory.food => Icons.shopping_basket_outlined,
    GoodsCategory.other => Icons.category_outlined,
  };
}

extension VehicleIcon on VehicleKind {
  IconData get icon => switch (this) {
    VehicleKind.motorcycle => Icons.two_wheeler_outlined,
    VehicleKind.car => Icons.directions_car_outlined,
    VehicleKind.suzuki => Icons.local_shipping_outlined,
    VehicleKind.pickup => Icons.airport_shuttle_outlined,
    VehicleKind.jumbo => Icons.local_shipping_outlined,
    VehicleKind.truck => Icons.fire_truck_outlined,
    VehicleKind.trailer => Icons.rv_hookup_outlined,
  };
}

extension StatusIcon on ShipmentStatus {
  IconData get icon => switch (this) {
    ShipmentStatus.awaitingApproval => Icons.how_to_reg_outlined,
    ShipmentStatus.open => Icons.campaign_outlined,
    ShipmentStatus.awaitingPayment => Icons.payments_outlined,
    ShipmentStatus.funded => Icons.verified_user_outlined,
    ShipmentStatus.headingToPickup => Icons.near_me_outlined,
    ShipmentStatus.inTransit => Icons.local_shipping_outlined,
    ShipmentStatus.atReceiver => Icons.fact_check_outlined,
    ShipmentStatus.returning => Icons.undo_rounded,
    ShipmentStatus.disputed => Icons.gavel_outlined,
    ShipmentStatus.delivered => Icons.check_circle_outline_rounded,
    ShipmentStatus.returned => Icons.assignment_return_outlined,
    ShipmentStatus.resolved => Icons.task_alt_rounded,
    ShipmentStatus.cancelled => Icons.cancel_outlined,
    ShipmentStatus.expired => Icons.timer_off_outlined,
  };
}
