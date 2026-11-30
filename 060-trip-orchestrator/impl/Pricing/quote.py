# Stdlib-only pricing. The fee is 7% of the package, a party of three or more
# gets 5% off; money is integer cents, so the edge stores what this returns.
def quote(input, io):
    try:
        flight = int(input.get("flightCents") or 0)
        hotel = int(input.get("hotelCents") or 0)
        guests = int(input.get("guests") or 0)
    except (TypeError, ValueError):
        raise ArcError("Invalid")
    if guests < 1 or guests > 6 or flight < 0 or hotel < 0:
        raise ArcError("Invalid")

    flight_cents = flight * guests
    hotel_cents = hotel * guests
    base = flight_cents + hotel_cents
    fee = int(round(base * 7 / 100))
    discount = int(round(base * 5 / 100)) if guests >= 3 else 0
    return {
        "flightCents": flight_cents,
        "hotelCents": hotel_cents,
        "feeCents": fee,
        "discountCents": discount,
        "amountCents": base + fee - discount,
    }
