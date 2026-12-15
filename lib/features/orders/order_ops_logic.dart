import '../delivery/delivery_models.dart';
import '../ordering/order_models.dart';

/// A dish can still be added while the kitchen has not finished the order.
bool canAddDishes(String status) =>
    status == OrderStatus.fresh || status == OrderStatus.confirmed || status == OrderStatus.preparing;

/// The delivery view of an order, built from what the order screen already
/// holds, so the rider sheet can be reused as it is.
DeliveryOrder deliveryOrderOf(OrderHeader order) {
  return DeliveryOrder(
    id: order.id,
    orderNo: order.orderNo,
    status: order.status,
    customerName: order.customerName,
    riderId: order.riderId,
    riderName: order.rider?.name,
    riderPhone: order.rider?.phone,
    deliveryRef: order.rider?.ref,
    riderAssignedAt: order.rider?.assignedAt,
    amountDue: order.amountDue,
    total: order.total,
    paymentStatus: order.paymentStatus,
  );
}
