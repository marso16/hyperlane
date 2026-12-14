import 'package:material_ui/material_ui.dart';

import '../widgets/screen_frame.dart';

/// Logbook: history of sent and received transfers.
class LogbookScreen extends StatelessWidget {
  const LogbookScreen({super.key});

  @override
  Widget build(BuildContext context) {
    return const ScreenFrame(
      title: 'Logbook',
      caption: 'Every trip, sent and received.',
      children: [
        LaneEmptyState(message: 'No trips logged yet.'),
      ],
    );
  }
}
