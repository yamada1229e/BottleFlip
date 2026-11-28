class PwaInfo {
  const PwaInfo({
    this.supported = false,
    this.installed = false,
    this.installable = false,
    this.offlineReady = false,
    this.updateReady = false,
    this.offlineIssue = false,
    this.extrasReady = false,
    this.preparing = false,
  });

  final bool supported, installed, installable, offlineReady, updateReady;
  final bool offlineIssue, extrasReady, preparing;
}
