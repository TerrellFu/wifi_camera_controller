import 'package:flutter/material.dart';

import '../app/theme.dart';
import '../features/record/record_controller.dart';
import '../features/record/record_state.dart';

/// REC / Stop control bound to [RecordController] (no direct CameraService).
///
/// Layout height is fixed so label changes do not shift the button.
class RecordControlWidget extends StatelessWidget {
  const RecordControlWidget({
    super.key,
    required this.controller,
  });

  final RecordController controller;

  /// Button + gaps + label (timer lives on the preview overlay).
  static const double preferredHeight = 100;

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: controller,
      builder: (context, _) {
        final state = controller.recordState;
        final busy = controller.isBusy;
        final label = switch (state) {
          RecordState.idle || RecordState.error => 'REC',
          RecordState.starting => 'Starting...',
          RecordState.recording => 'Stop',
          RecordState.stopping => 'Stopping...',
        };
        final recordingLook =
            state == RecordState.recording || state == RecordState.stopping;

        return SizedBox(
          height: preferredHeight,
          width: 160,
          child: Column(
            children: [
              Semantics(
                button: true,
                label: label,
                child: Material(
                  color: Colors.black54,
                  shape: const CircleBorder(),
                  child: InkWell(
                    customBorder: const CircleBorder(),
                    onTap: busy
                        ? null
                        : () async {
                            if (state == RecordState.idle ||
                                state == RecordState.error) {
                              if (state == RecordState.error) {
                                controller.clearError();
                              }
                              await controller.startRecord();
                            } else if (state == RecordState.recording) {
                              await controller.stopRecord();
                            }
                          },
                    child: SizedBox(
                      width: 72,
                      height: 72,
                      child: Center(
                        child: AnimatedContainer(
                          duration: const Duration(milliseconds: 180),
                          width: recordingLook ? 24 : 30,
                          height: recordingLook ? 24 : 30,
                          decoration: BoxDecoration(
                            color: AppColors.record,
                            borderRadius: BorderRadius.circular(
                              recordingLook ? 4 : 30,
                            ),
                            border: Border.all(color: Colors.white, width: 2),
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
              const SizedBox(height: 8),
              SizedBox(
                height: 18,
                child: ExcludeSemantics(
                  child: Text(
                    label,
                    textAlign: TextAlign.center,
                    style: TextStyle(
                      color: busy
                          ? AppColors.textSecondary
                          : AppColors.textPrimary,
                      fontWeight: FontWeight.w700,
                      fontSize: 13,
                      height: 1.2,
                    ),
                  ),
                ),
              ),
              if (controller.errorMessage != null)
                Padding(
                  padding: const EdgeInsets.only(top: 2),
                  child: Text(
                    controller.errorMessage!,
                    textAlign: TextAlign.center,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      color: AppColors.disconnected,
                      fontSize: 11,
                      height: 1.1,
                    ),
                  ),
                ),
            ],
          ),
        );
      },
    );
  }
}
