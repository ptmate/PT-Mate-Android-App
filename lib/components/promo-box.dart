import 'package:cloud_functions/cloud_functions.dart';
import 'package:flutter/material.dart';
import 'package:ptmate_client/_data/variables.dart';
import 'package:ptmate_client/main.dart';

// Discount codes (same behaviour as the member web portal).
// Codes are created by the trainer and stored in /promocodes/{space id}.
// validatePromoCodeV2 checks the code, connectedPaymentV2 /
// connectedCreateSubscriptionV2 check it again and work out the charge.

class PromoData {
  String promoId = "";
  String code = "";
  String coupon = "";
  String discountDisplay = "";
  int discountCents = 0;
  int finalPriceCents = 0;

  // Fields the payment / subscription functions need when a code is applied
  static Map<String, dynamic> params(PromoData? data) {
    if (data == null) return <String, dynamic>{};
    return <String, dynamic>{
      "coupon": data.coupon,
      "discount": data.discountDisplay,
      "promoId": data.promoId,
      "promoCode": data.code,
    };
  }
}

class PromoBox extends StatefulWidget {
  // Regular price of the product (not in cents)
  final double price;
  // Called with the applied code, or null when it is removed
  final Function(PromoData?) onChanged;

  PromoBox({Key? key, required this.price, required this.onChanged})
      : super(key: key);

  @override
  _PromoBoxState createState() => _PromoBoxState();
}

class _PromoBoxState extends State<PromoBox> {
  final TextEditingController _field = TextEditingController();
  PromoData? data;
  bool loading = false;
  String error = "";

  @override
  void didUpdateWidget(PromoBox old) {
    super.didUpdateWidget(old);
    // Price changed (other product) so the applied code no longer matches
    if (old.price != widget.price && data != null) {
      data = null;
      _field.text = "";
    }
  }

  @override
  void dispose() {
    _field.dispose();
    super.dispose();
  }

  _apply() async {
    var code = _field.text.trim();
    if (code == "") {
      setState(() {
        error = "Please enter a discount code";
      });
      return;
    }
    FocusScope.of(context).unfocus();
    setState(() {
      loading = true;
      error = "";
    });
    try {
      HttpsCallable callable =
          FirebaseFunctions.instance.httpsCallable('validatePromoCodeV2');
      var result = await callable.call(<String, dynamic>{
        "code": code,
        "uid": GlobalData.space.id,
        "memberId": GlobalData.space.client,
        "account": GlobalData.space.stripe,
      });
      var res = result.data;
      if (!mounted) return;
      if (res is Map && res["valid"] == true) {
        var priceCents = (widget.price * 100).round();
        var d = PromoData();
        d.promoId = (res["promoId"] ?? "").toString();
        d.code = (res["code"] ?? code.toUpperCase()).toString();
        d.coupon = (res["coupon"] ?? d.code).toString();
        var percent = res["percentOff"];
        var cents = res["amountOffCents"];
        if (percent is num && percent > 0) {
          d.discountDisplay =
              (percent == percent.roundToDouble() ? percent.toInt().toString() : percent.toString()) +
                  "% OFF";
          d.discountCents = (priceCents * percent / 100).round();
        } else if (cents is num && cents > 0) {
          d.discountDisplay =
              GlobalUI.curSym + (cents / 100).toStringAsFixed(2) + " OFF";
          d.discountCents = cents.round();
        }
        d.finalPriceCents =
            priceCents - d.discountCents < 0 ? 0 : priceCents - d.discountCents;
        setState(() {
          data = d;
          loading = false;
        });
        widget.onChanged(d);
      } else {
        setState(() {
          loading = false;
          error = (res is Map && res["message"] != null)
              ? res["message"].toString()
              : "Invalid discount code for this trainer.";
        });
        widget.onChanged(null);
      }
    } catch (e) {
      if (!mounted) return;
      setState(() {
        loading = false;
        error = "Couldn't check the discount code. Please try again.";
      });
      widget.onChanged(null);
    }
  }

  _remove() {
    setState(() {
      data = null;
      error = "";
      _field.text = "";
    });
    widget.onChanged(null);
  }

  Widget _summaryRow(String label, String value,
      {bool bold = false, Color? color}) {
    return Padding(
      padding: EdgeInsets.only(top: 4),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          Text(label,
              style: TextStyle(
                  color: color ?? AppColors.textColor,
                  fontWeight: bold ? FontWeight.w700 : FontWeight.w400,
                  fontSize: 14)),
          Text(value,
              style: TextStyle(
                  color: color ?? AppColors.textColor,
                  fontWeight: bold ? FontWeight.w700 : FontWeight.w400,
                  fontSize: 14)),
        ],
      ),
    );
  }

  Widget _renderApplied() {
    var d = data!;
    var sym = GlobalUI.curSym;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Container(
          padding: EdgeInsets.fromLTRB(14, 0, 4, 0),
          height: 44,
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(8.0),
            border: Border.all(color: AppColors.PrimaryColor),
            color: AppColors.PrimaryColor.withOpacity(0.12),
          ),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Flexible(
                child: Text(
                  "✓ " + d.code + " (" + d.discountDisplay + ")",
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                      color: AppColors.PrimaryColor,
                      fontWeight: FontWeight.w700,
                      fontSize: 14),
                ),
              ),
              TextButton(
                onPressed: _remove,
                child: Text("Remove",
                    style: TextStyle(
                        color: Color(0xFFFF5C5C),
                        fontWeight: FontWeight.w700,
                        fontSize: 13)),
              ),
            ],
          ),
        ),
        Container(
          margin: EdgeInsets.only(top: 12),
          padding: EdgeInsets.fromLTRB(14, 8, 14, 12),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(8.0),
            border: Border.all(color: AppColors.PrimaryColor.withOpacity(0.4)),
          ),
          child: Column(
            children: [
              _summaryRow("Regular Price:",
                  sym + widget.price.toStringAsFixed(2)),
              _summaryRow("Discount (" + d.discountDisplay + "):",
                  "-" + sym + (d.discountCents / 100).toStringAsFixed(2),
                  color: AppColors.PrimaryColor),
              _summaryRow("Total To Pay:",
                  sym + (d.finalPriceCents / 100).toStringAsFixed(2),
                  bold: true),
            ],
          ),
        ),
      ],
    );
  }

  Widget _renderInput() {
    return Row(
      children: [
        Expanded(
          child: Container(
            height: 44,
            padding: EdgeInsets.fromLTRB(12, 0, 8, 0),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.horizontal(left: Radius.circular(8.0)),
              color: AppColors.fieldColor,
            ),
            child: TextField(
              controller: _field,
              textCapitalization: TextCapitalization.characters,
              autocorrect: false,
              style: TextStyle(color: AppColors.textColor),
              decoration: InputDecoration(
                border: InputBorder.none,
                hintText: "Enter discount code",
                hintStyle: TextStyle(color: AppColors.textColor.withOpacity(0.5)),
              ),
              onChanged: (text) {
                if (error != "") {
                  setState(() {
                    error = "";
                  });
                }
              },
              onSubmitted: (text) => _apply(),
            ),
          ),
        ),
        Material(
          color: AppColors.PrimaryColor,
          borderRadius: BorderRadius.horizontal(right: Radius.circular(8.0)),
          child: InkWell(
            borderRadius: BorderRadius.horizontal(right: Radius.circular(8.0)),
            onTap: loading ? null : _apply,
            child: Container(
              width: 100,
              height: 44,
              alignment: Alignment.center,
              child: Text(
                loading ? "CHECKING..." : "APPLY",
                style: TextStyle(
                    color: AppColors.WhiteColor,
                    fontWeight: FontWeight.w700,
                    fontSize: 13),
              ),
            ),
          ),
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          "DISCOUNT CODE",
          style: TextStyle(
              color: AppColors.textColor.withOpacity(0.6),
              fontWeight: FontWeight.w700,
              fontSize: 12),
        ),
        Container(height: 6),
        data != null ? _renderApplied() : _renderInput(),
        error != ""
            ? Padding(
                padding: EdgeInsets.only(top: 6),
                child: Text(error,
                    style: TextStyle(color: Color(0xFFFF5C5C), fontSize: 12)),
              )
            : Container(),
      ],
    );
  }
}
