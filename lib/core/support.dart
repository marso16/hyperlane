/// Where people can donate to support Hyperlane. Shown in Settings and in
/// the README; keep both in step.
class DonationAddress {
  const DonationAddress({required this.coin, required this.network, required this.address});

  /// What to send, e.g. `USDT`.
  final String coin;

  /// The only network to send it on. Coins sent on another network are lost.
  final String network;
  final String address;
}

const donationAddresses = [
  DonationAddress(coin: 'USDT', network: 'TRON (TRC20)', address: 'TV8Hy9fdsjkQt7hE5GnVkDMAWFhMCTVNzo'),
  DonationAddress(coin: 'Bitcoin', network: 'Bitcoin', address: 'bc1qv7vt2nnn80t484twmcnhx9hsgnw2unny0zsn9t'),
];
