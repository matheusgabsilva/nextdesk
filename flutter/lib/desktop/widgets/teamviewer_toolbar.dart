part of 'remote_toolbar.dart';

class TeamViewerToolbar extends StatefulWidget {
  final String id;
  final FFI ffi;
  final ToolbarState state;
  final Function(VoidCallback) setRemoteState;

  const TeamViewerToolbar({
    Key? key,
    required this.id,
    required this.ffi,
    required this.state,
    required this.setRemoteState,
  }) : super(key: key);

  @override
  State<TeamViewerToolbar> createState() => _TeamViewerToolbarState();
}

class _TeamViewerToolbarState extends State<TeamViewerToolbar> {
  final GlobalKey _chatButtonKey = GlobalKey();
  final RxBool _muteState = false.obs;
  final RxString _viewStyleState = ''.obs;
  Worker? _piSetWorker;

  FFI get ffi => widget.ffi;
  String get id => widget.id;
  PeerInfo get pi => ffi.ffiModel.pi;
  FfiModel get ffiModel => ffi.ffiModel;
  Map<String, bool> get perms => ffiModel.permissions;
  bool get isDefaultConn => ffi.connType == ConnType.defaultConn;

  @override
  void initState() {
    super.initState();
    ffi.canvasModel.addListener(_onCanvasModelChanged);
    _piSetWorker = ever(ffi.ffiModel.pi.isSet, (bool ready) {
      if (ready) {
        _refreshQuickStates();
      }
    });
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      await widget.state.init(ffi.sessionId);
      _refreshQuickStates();
    });
  }

  @override
  void dispose() {
    ffi.canvasModel.removeListener(_onCanvasModelChanged);
    _piSetWorker?.dispose();
    super.dispose();
  }

  void _onCanvasModelChanged() {
    _refreshQuickStates();
  }

  Future<void> _refreshQuickStates() async {
    if (!mounted) return;
    _muteState.value = bind.sessionGetToggleOptionSync(
        sessionId: ffi.sessionId, arg: 'disable-audio');
    final vs = await bind.sessionGetViewStyle(sessionId: ffi.sessionId);
    if (mounted && vs != null) {
      _viewStyleState.value = vs;
    }
  }

  void _setFullscreen(bool v) {
    stateGlobal.setFullscreen(v);
  }

  Future<void> _closeSession() async {
    if (await showConnEndAuditDialogCloseCanceled(ffi: ffi)) {
      return;
    }
    closeConnection(id: id);
  }

  void _connectWithToken({
    bool isFileTransfer = false,
    bool isViewCamera = false,
    bool isTcpTunneling = false,
    bool isTerminal = false,
  }) {
    final connToken = bind.sessionGetConnToken(sessionId: ffi.sessionId);
    connect(
      context,
      id,
      loginMethod: bind.sessionGetCommonSync(
              sessionId: ffi.sessionId, key: 'login_method', param: '') ??
          '',
      isFileTransfer: isFileTransfer,
      isViewCamera: isViewCamera,
      isTerminal: isTerminal,
      isTcpTunneling: isTcpTunneling,
      connToken: connToken,
    );
  }

  void _openTextChat() {
    final renderBox =
        _chatButtonKey.currentContext?.findRenderObject() as RenderBox?;
    Offset? initPos;
    if (renderBox != null) {
      final pos = renderBox.localToGlobal(Offset.zero);
      initPos = Offset(pos.dx, pos.dy + 38);
    }
    ffi.chatModel.changeCurrentKey(MessageKey(ffi.id, ChatModel.clientModeID));
    ffi.chatModel.toggleChatOverlay(chatInitPos: initPos);
  }

  Future<void> _sendClipboardKeystrokes() async {
    final isWaylandPeer = pi.platform == kPeerPlatformLinux && pi.isWayland;
    Future<void> send() async {
      final data = await Clipboard.getData(Clipboard.kTextPlain);
      if (data != null && data.text != null) {
        bind.sessionInputString(sessionId: ffi.sessionId, value: data.text ?? '');
      }
    }

    final allowWaylandKeyboard =
        mainGetPeerBoolOptionSync(id, kPeerOptionAllowWaylandKeyboard);
    if (shouldShowWaylandKeyboardPrompt(
      connectionId: ffi.sessionId.toString(),
      isWaylandPeer: isWaylandPeer,
      allowWaylandKeyboardRemembered: allowWaylandKeyboard,
    )) {
      ffi.inputModel.keyboardInputAllowed = false;
      showWaylandKeyboardInputWarningDialog(
        id: id,
        connectionId: ffi.sessionId.toString(),
        ffi: ffi,
        onEnable: send,
      );
      return;
    }
    await send();
  }

  void _takeScreenshot() {
    if (ffiModel.timerScreenshot != null) return;
    if (pi.currentDisplay == kAllDisplayValue) {
      msgBox(
        ffi.sessionId,
        'custom-nook-nocancel-hasclose-info',
        'Take screenshot',
        'screenshot-merged-screen-not-supported-tip',
        '',
        ffi.dialogManager,
      );
      return;
    }
    bind.sessionTakeScreenshot(
        sessionId: ffi.sessionId, display: pi.currentDisplay);
    ffiModel.timerScreenshot = Timer(const Duration(seconds: 30), () {
      ffiModel.timerScreenshot = null;
    });
    if (mounted) setState(() {});
  }

  bool get _canSendCtrlAltDel =>
      isDefaultConn &&
      !ffiModel.viewOnly &&
      ffiModel.keyboard &&
      (pi.platform == kPeerPlatformWindows ||
          pi.platform == kPeerPlatformLinux ||
          pi.sasEnabled);

  void _triggerCtrlAltDel() {
    if (pi.platform == kPeerPlatformWindows &&
        !pi.sasEnabled &&
        ffi.elevationModel.showRequestMenu) {
      showRequestElevationDialog(ffi.sessionId, ffi.dialogManager);
      return;
    }
    bind.sessionCtrlAltDel(sessionId: ffi.sessionId);
  }

  bool get _canLockRemote =>
      isDefaultConn && !ffiModel.viewOnly && ffiModel.keyboard;

  bool get _canBlockInput =>
      isDefaultConn &&
      ffiModel.keyboard &&
      perms['block_input'] != false &&
      pi.platform == kPeerPlatformWindows;

  bool get _canSwitchSides =>
      isDefaultConn &&
      isDesktop &&
      ffiModel.keyboard &&
      pi.platform != kPeerPlatformAndroid &&
      versionCmp(pi.version, '1.2.0') >= 0 &&
      bind.mainGetBuildinOption(key: kOptionHideToolbarSwitchSides) != 'Y' &&
      bind.peerGetSessionsCount(id: id, connType: ffi.connType.index) == 1;

  bool get _canScreenshot {
    if (!(isDefaultConn || ffi.connType == ConnType.viewCamera) ||
        !isDesktop ||
        bind.mainGetBuildinOption(key: kOptionHideToolbarScreenshot) == 'Y') {
      return false;
    }
    return bind.sessionGetCommonSync(
            sessionId: ffi.sessionId,
            key: 'is_screenshot_supported',
            param: '') ==
        'true';
  }

  bool get _showMultiDisplay =>
      pi.displaysCount.value > 1 &&
      (PrivacyModeState.find(id).isEmpty ||
          allowDisplaySwitchInPrivacyMode(
              pi, PrivacyModeState.find(id).value));

  @override
  Widget build(BuildContext context) {
    return Obx(() {
      // Rebuild toolbar menus and quick actions once peer info arrives.
      final _ = pi.isSet.value;
      if (!widget.state.initialized.value || widget.state.hide.value) {
        return const SizedBox.shrink();
      }
      if (widget.state.collapse.isTrue) {
        return const SizedBox.shrink();
      }

      final bgColor = Theme.of(context)
              .menuBarTheme
              .style
              ?.backgroundColor
              ?.resolve(MaterialState.values.toSet()) ??
          Theme.of(context).colorScheme.surface;
      final dividerColor =
          _ToolbarTheme.dividerColor(context) ?? _ToolbarTheme.borderColor(context);

      return Container(
        height: 38,
        width: double.infinity,
        decoration: BoxDecoration(
          color: bgColor,
          border: Border(
            bottom: BorderSide(color: dividerColor, width: 1),
          ),
        ),
        padding: const EdgeInsets.symmetric(horizontal: 6),
        child: Theme(
          data: _toolbarThemeData(context, bgColor),
          child: Row(
            children: [
              _buildLeftMenus(context),
              Expanded(
                child: Align(
                  alignment: Alignment.center,
                  child: SingleChildScrollView(
                    scrollDirection: Axis.horizontal,
                    child: _buildCenterQuickActions(context),
                  ),
                ),
              ),
              _buildRightUtilities(context),
            ],
          ),
        ),
      );
    });
  }

  ThemeData _toolbarThemeData(BuildContext context, Color bgColor) {
    return Theme.of(context).copyWith(
      menuButtonTheme: MenuButtonThemeData(
        style: ButtonStyle(
          minimumSize: const MaterialStatePropertyAll(Size(64, 32)),
          textStyle: const MaterialStatePropertyAll(
            TextStyle(fontWeight: FontWeight.normal, fontSize: 13),
          ),
          shape: MaterialStatePropertyAll(
            RoundedRectangleBorder(
              borderRadius:
                  BorderRadius.circular(_ToolbarTheme.menuButtonBorderRadius),
            ),
          ),
        ),
      ),
      dividerTheme: DividerThemeData(
        space: _ToolbarTheme.dividerSpaceToAction,
        color: _ToolbarTheme.dividerColor(context),
      ),
      menuBarTheme: MenuBarThemeData(
        style: MenuStyle(
          backgroundColor: MaterialStatePropertyAll(bgColor),
          padding: const MaterialStatePropertyAll(EdgeInsets.zero),
          elevation: const MaterialStatePropertyAll(0),
          shape: const MaterialStatePropertyAll(BeveledRectangleBorder()),
        ),
      ),
    );
  }

  Widget _buildLeftMenus(BuildContext context) {
    final textStyle = Theme.of(context).textTheme.bodyMedium?.copyWith(
          fontSize: 13,
          fontWeight: FontWeight.w500,
        );

    Widget topMenuLabel(String key) {
      return Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(translate(key), style: textStyle),
          const SizedBox(width: 2),
          Icon(
            Icons.keyboard_arrow_down,
            size: 16,
            color: textStyle?.color?.withOpacity(0.75),
          ),
        ],
      );
    }

    final topLevelStyle = ButtonStyle(
      backgroundColor: const MaterialStatePropertyAll(Colors.transparent),
      overlayColor: MaterialStateProperty.resolveWith((states) {
        if (states.contains(MaterialState.hovered) ||
            states.contains(MaterialState.focused)) {
          return Theme.of(context).hoverColor;
        }
        return Colors.transparent;
      }),
      padding: const MaterialStatePropertyAll(
          EdgeInsets.symmetric(horizontal: 10, vertical: 4)),
      minimumSize: const MaterialStatePropertyAll(Size(0, 30)),
      shape: MaterialStatePropertyAll(
        RoundedRectangleBorder(borderRadius: BorderRadius.circular(4)),
      ),
    );

    void refreshOnMenuOpen() {
      _refreshQuickStates();
      if (mounted) setState(() {});
    }

    final actionsMenu = SubmenuButton(
      style: topLevelStyle,
      menuStyle: _ToolbarTheme.defaultMenuStyle(context),
      onOpen: refreshOnMenuOpen,
      menuChildren: _buildActionsMenuItems(context)
          .map((e) => _buildPointerTrackWidget(e, ffi))
          .toList(),
      child: topMenuLabel('Actions'),
    );

    final viewMenu = bind.mainGetBuildinOption(
                key: kOptionHideToolbarDisplaySettings) ==
            'Y'
        ? SubmenuButton(
            style: topLevelStyle,
            menuStyle: _ToolbarTheme.defaultMenuStyle(context),
            onOpen: refreshOnMenuOpen,
            menuChildren: _buildViewHeaderItems(context)
                .map((e) => _buildPointerTrackWidget(e, ffi))
                .toList(),
            child: topMenuLabel('View'),
          )
        : _DisplayMenu(
            id: id,
            ffi: ffi,
            state: widget.state,
            setFullscreen: _setFullscreen,
            customButtonBuilder: (ctx, displayChildrenBuilder) {
              return SubmenuButton(
                style: topLevelStyle,
                menuStyle: _ToolbarTheme.defaultMenuStyle(ctx),
                onOpen: refreshOnMenuOpen,
                menuChildren: [
                  ..._buildViewHeaderItems(ctx),
                  const Divider(),
                  ...displayChildrenBuilder(refreshOnMenuOpen),
                ].map((e) => _buildPointerTrackWidget(e, ffi)).toList(),
                child: topMenuLabel('View'),
              );
            },
          );

    final communicateMenu = SubmenuButton(
      style: topLevelStyle,
      menuStyle: _ToolbarTheme.defaultMenuStyle(context),
      onOpen: refreshOnMenuOpen,
      menuChildren: _buildCommunicateMenuItems(context)
          .map((e) => _buildPointerTrackWidget(e, ffi))
          .toList(),
      child: topMenuLabel('Communicate'),
    );

    final filesExtrasMenu = SubmenuButton(
      style: topLevelStyle,
      menuStyle: _ToolbarTheme.defaultMenuStyle(context),
      onOpen: refreshOnMenuOpen,
      menuChildren: _buildFilesAndExtrasMenuItems(context)
          .map((e) => _buildPointerTrackWidget(e, ffi))
          .toList(),
      child: topMenuLabel('Files & extras'),
    );

    return MenuBar(
      children: [
        actionsMenu,
        viewMenu,
        communicateMenu,
        filesExtrasMenu,
      ],
    );
  }

  List<Widget> _buildActionsMenuItems(BuildContext context) {
    final List<Widget> items = [
      MenuButton(
        ffi: ffi,
        onPressed: _closeSession,
        child: Text(translate('End session')),
      ),
    ];

    if (pi.isSet.isFalse) {
      return items;
    }

    items.add(const Divider());

    if (_canSendCtrlAltDel) {
      items.add(MenuButton(
        ffi: ffi,
        onPressed: _triggerCtrlAltDel,
        child: Text(translate('Insert Ctrl + Alt + Del')),
      ));
    }

    if (_canLockRemote) {
      items.add(MenuButton(
        ffi: ffi,
        onPressed: () => bind.sessionLockScreen(sessionId: ffi.sessionId),
        child: Text(translate('Insert Lock')),
      ));
    }

    if (isDefaultConn && ffiModel.keyboard && !ffiModel.isPeerAndroid) {
      final enabled = !ffiModel.viewOnly;
      final lockEnd = bind.sessionGetToggleOptionSync(
          sessionId: ffi.sessionId, arg: 'lock-after-session-end');
      items.add(CkbMenuButton(
        ffi: ffi,
        value: lockEnd,
        onChanged: enabled
            ? (v) {
                if (v == null) return;
                bind.sessionToggleOption(
                    sessionId: ffi.sessionId, value: 'lock-after-session-end');
              }
            : null,
        child: Text(translate('Lock after session end')),
      ));
    }

    if (isDefaultConn &&
        perms['restart'] != false &&
        (pi.platform == kPeerPlatformLinux ||
            pi.platform == kPeerPlatformWindows ||
            pi.platform == kPeerPlatformMacOS)) {
      items.add(MenuButton(
        ffi: ffi,
        onPressed: () => showRestartRemoteDevice(
            pi, id, ffi.sessionId, ffi.dialogManager),
        child: Text(translate('Restart remote device')),
      ));
    }

    items.add(const Divider());

    if (_canBlockInput) {
      items.add(MenuButton(
        ffi: ffi,
        onPressed: () {
          final blockInput = BlockInputState.find(id);
          bind.sessionToggleOption(
              sessionId: ffi.sessionId,
              value: '${blockInput.value ? 'un' : ''}block-input');
          blockInput.value = !blockInput.value;
        },
        child: Obx(() => Text(translate(
            '${BlockInputState.find(id).value ? 'Unb' : 'B'}lock user input'))),
      ));
    }

    if (versionCmp(pi.version, '1.2.0') >= 0 && ffiModel.keyboard) {
      items.add(CkbMenuButton(
        ffi: ffi,
        value: ffiModel.viewOnly,
        onChanged: (value) async {
          if (value == null) return;
          await bind.sessionToggleOption(
              sessionId: ffi.sessionId, value: kOptionToggleViewOnly);
          final viewOnly = await bind.sessionGetToggleOption(
              sessionId: ffi.sessionId, arg: kOptionToggleViewOnly);
          ffiModel.setViewOnly(id, viewOnly ?? value);
          final showMyCursor = await bind.sessionGetToggleOption(
              sessionId: ffi.sessionId, arg: kOptionToggleShowMyCursor);
          ffiModel.setShowMyCursor(showMyCursor ?? value);
        },
        child: Text(translate('View Mode')),
      ));
    }

    if (isDefaultConn &&
        pi.platform != kPeerPlatformAndroid &&
        perms['keyboard'] != false &&
        bind.mainGetBuildinOption(
                key: kOptionHideToolbarSendClipboardKeystrokes) !=
            'Y') {
      items.add(MenuButton(
        ffi: ffi,
        onPressed: _sendClipboardKeystrokes,
        child: Text(translate('Send clipboard keystrokes')),
      ));
    }

    if (isDefaultConn &&
        perms['keyboard'] != false &&
        bind.mainGetBuildinOption(key: kOptionHideToolbarOsPassword) != 'Y') {
      items.add(MenuButton(
        ffi: ffi,
        onPressed: () =>
            handleOsPasswordAction(ffi.sessionId, ffi.dialogManager),
        trailingIcon: Transform.scale(
          scale: 0.8,
          child: IconButton(
            onPressed: () =>
                handleOsPasswordEditIcon(ffi.sessionId, ffi.dialogManager),
            icon: const Icon(Icons.edit),
          ),
        ),
        child: Text(translate('OS Password')),
      ));
    }

    if (isDefaultConn &&
        perms['keyboard'] != false &&
        ffi.elevationModel.showRequestMenu) {
      items.add(MenuButton(
        ffi: ffi,
        onPressed: () =>
            showRequestElevationDialog(ffi.sessionId, ffi.dialogManager),
        child: Text(translate('Request Elevation')),
      ));
    }

    if (isDefaultConn && ffiModel.keyboard && perms['clipboard'] != false) {
      final enabled = !ffiModel.viewOnly;
      var value = bind.sessionGetToggleOptionSync(
          sessionId: ffi.sessionId, arg: 'disable-clipboard');
      if (ffiModel.viewOnly) value = true;
      items.add(CkbMenuButton(
        ffi: ffi,
        value: value,
        onChanged: enabled
            ? (v) {
                if (v == null) return;
                bind.sessionToggleOption(
                    sessionId: ffi.sessionId, value: 'disable-clipboard');
              }
            : null,
        child: Text(translate('Disable clipboard')),
      ));
    }

    if (pi.platform == kPeerPlatformAndroid &&
        versionCmp(pi.version, '1.2.7') >= 0) {
      items.addAll([
        const Divider(),
        MenuButton(
            ffi: ffi,
            onPressed: () => ffi.inputModel.onMobileBack(),
            child: Text(translate('Back'))),
        MenuButton(
            ffi: ffi,
            onPressed: () => ffi.inputModel.onMobileHome(),
            child: Text(translate('Home'))),
        MenuButton(
            ffi: ffi,
            onPressed: () => ffi.inputModel.onMobileApps(),
            child: Text(translate('Apps'))),
      ]);
    }

    return items;
  }

  List<Widget> _buildViewHeaderItems(BuildContext context) {
    final List<Widget> items = [];
    if (_showMultiDisplay) {
      items.add(_SubmenuButton(
        ffi: ffi,
        menuChildren: [
          _MonitorMenu(
            id: id,
            ffi: ffi,
            edge: _ToolbarEdge.top,
            setRemoteState: widget.setRemoteState,
          ).buildMonitorSubmenuWidget(context),
        ],
        child: Text(translate('Select Monitor')),
      ));
    }
    items.add(MenuButton(
      ffi: ffi,
      onPressed: () => _setFullscreen(!stateGlobal.fullscreen.value),
      child: Obx(() => Text(translate(
          stateGlobal.fullscreen.isTrue ? 'Exit Fullscreen' : 'Fullscreen'))),
    ));
    if (pi.version.isNotEmpty) {
      items.add(MenuButton(
        ffi: ffi,
        onPressed: () => sessionRefreshVideo(ffi.sessionId, pi),
        child: Text(translate('Refresh')),
      ));
    }
    return items;
  }

  List<Widget> _buildCommunicateMenuItems(BuildContext context) {
    final List<Widget> items = [
      MenuButton(
        ffi: ffi,
        onPressed: _openTextChat,
        child: Text(translate('Text chat')),
      ),
    ];

    if (!isWeb &&
        bind.mainGetBuildinOption(key: kOptionHideToolbarVoiceCall) != 'Y') {
      items.add(Obx(() {
        final status = ffi.chatModel.voiceCallStatus.value;
        if (status == VoiceCallStatus.connected ||
            status == VoiceCallStatus.waitingForResponse) {
          return MenuButton(
            ffi: ffi,
            onPressed: () =>
                bind.sessionCloseVoiceCall(sessionId: ffi.sessionId),
            child: Text(translate('Stop voice call')),
          );
        }
        return MenuButton(
          ffi: ffi,
          onPressed: () =>
              bind.sessionRequestVoiceCall(sessionId: ffi.sessionId),
          child: Text(translate('Voice call')),
        );
      }));
    }

    if (isDefaultConn && perms['audio'] != false) {
      final muted = bind.sessionGetToggleOptionSync(
          sessionId: ffi.sessionId, arg: 'disable-audio');
      items.add(CkbMenuButton(
        ffi: ffi,
        value: muted,
        onChanged: (v) async {
          if (v == null) return;
          await bind.sessionToggleOption(
              sessionId: ffi.sessionId, value: 'disable-audio');
          _muteState.value = bind.sessionGetToggleOptionSync(
              sessionId: ffi.sessionId, arg: 'disable-audio');
        },
        child: Text(translate('Mute')),
      ));
    }

    if (_canSwitchSides) {
      items.add(const Divider());
      items.add(MenuButton(
        ffi: ffi,
        onPressed: () =>
            showConfirmSwitchSidesDialog(ffi.sessionId, id, ffi.dialogManager),
        child: Text(translate('Switch Sides')),
      ));
    }

    return items;
  }

  List<Widget> _buildFilesAndExtrasMenuItems(BuildContext context) {
    final List<Widget> items = [];

    if (isDefaultConn && isDesktop) {
      items.add(MenuButton(
        ffi: ffi,
        onPressed: () => _connectWithToken(isFileTransfer: true),
        child: Text(translate('Transfer file')),
      ));
    }

    if (_canScreenshot) {
      items.add(MenuButton(
        ffi: ffi,
        onPressed: ffiModel.timerScreenshot != null ? null : _takeScreenshot,
        child: Text(ffiModel.timerScreenshot != null
            ? '${translate('Taking screenshot')} ...'
            : translate('Take screenshot')),
      ));
    }

    if (!isWeb) {
      final recordingModel = Provider.of<RecordingModel>(context, listen: false);
      final hideRecordingButton =
          bind.mainGetLocalOption(key: kOptionHideRecordingButton) == 'Y';
      if (!hideRecordingButton &&
          (recordingModel.start || ffiModel.permissions['recording'] != false)) {
        items.add(MenuButton(
          ffi: ffi,
          onPressed: () => recordingModel.toggle(),
          child: Text(translate(recordingModel.start
              ? 'Stop session recording'
              : 'Start session recording')),
        ));
      }
    }

    if (isDefaultConn &&
        ffiModel.keyboard &&
        bind.mainGetBuildinOption(key: kOptionHideToolbarKeyboardSettings) !=
            'Y') {
      items.add(const Divider());
      items.add(_KeyboardMenu(
        id: id,
        ffi: ffi,
        customButtonBuilder: (ctx, keyboardChildrenBuilder) {
          return _SubmenuButton(
            ffi: ffi,
            menuChildren: keyboardChildrenBuilder(),
            child: Text(translate('Keyboard and mouse')),
          );
        },
      ));
    }

    if (isDefaultConn && !bind.isDisableAccount()) {
      items.add(MenuButton(
        ffi: ffi,
        onPressed: () async {
          bool isLogin =
              bind.mainGetLocalOption(key: 'access_token').isNotEmpty;
          if (!isLogin) {
            final res = await loginDialog();
            if (res != true) return;
            if (isDesktop) {
              rustDeskWinManager.call(
                  WindowType.Main, kWindowRefreshCurrentUser, "");
            }
          }
          showAuditDialog(ffi);
        },
        child: Text(translate('Note')),
      ));
    }

    if (isDefaultConn && isDesktop) {
      if (bind.mainGetBuildinOption(key: kOptionHideToolbarViewCamera) != 'Y') {
        items.add(MenuButton(
          ffi: ffi,
          onPressed: () => _connectWithToken(isViewCamera: true),
          child: Text(translate('View camera')),
        ));
      }
      if (bind.mainGetBuildinOption(key: kOptionHideToolbarTerminal) != 'Y') {
        items.add(MenuButton(
          ffi: ffi,
          onPressed: () => _connectWithToken(isTerminal: true),
          child: Text('${translate('Terminal')} (beta)'),
        ));
      }
      if (bind.mainGetBuildinOption(key: kOptionHideToolbarTcpTunneling) !=
          'Y') {
        items.add(MenuButton(
          ffi: ffi,
          onPressed: () => _connectWithToken(isTcpTunneling: true),
          child: Text(translate('TCP tunneling')),
        ));
      }
    }

    items.add(const Divider());
    items.add(MenuButton(
      ffi: ffi,
      onPressed: () => widget.state.switchCollapse(ffi.sessionId),
      child: Text(translate('Collapse toolbar')),
    ));

    return items;
  }

  Widget _buildCenterQuickActions(BuildContext context) {
    final List<Widget> buttons = [];

    if (pi.isSet.isTrue) {
      // Switch display
      buttons.add(Obx(() {
        if (!_showMultiDisplay) return const SizedBox.shrink();
        final cycle = _MonitorCycle(id, ffi);
        return _TvQuickIconButton(
          tooltip: cycle.tooltip,
          onPressed: cycle.next,
          child: Stack(
            alignment: const Alignment(0, -0.15),
            children: [
              const Icon(Icons.desktop_windows_outlined, size: 19),
              Text(
                cycle.label,
                style: const TextStyle(
                  fontSize: 9,
                  fontWeight: FontWeight.bold,
                  height: 1,
                ),
              ),
            ],
          ),
        );
      }));

      // Send Ctrl+Alt+Del
      if (_canSendCtrlAltDel) {
        buttons.add(_TvCtrlAltDelButton(
          tooltip: translate('Insert Ctrl + Alt + Del'),
          onPressed: _triggerCtrlAltDel,
        ));
      }

      // Lock remote screen
      if (_canLockRemote) {
        buttons.add(_TvQuickIconButton(
          tooltip: translate('Insert Lock'),
          icon: Icons.lock_outline,
          onPressed: () => bind.sessionLockScreen(sessionId: ffi.sessionId),
        ));
      }

      // Block user input
      if (_canBlockInput) {
        buttons.add(Obx(() {
          final blocked = BlockInputState.find(id).value;
          return _TvQuickIconButton(
            tooltip: translate('${blocked ? 'Unb' : 'B'}lock user input'),
            icon: Icons.pan_tool_outlined,
            active: blocked,
            onPressed: () {
              final blockInput = BlockInputState.find(id);
              bind.sessionToggleOption(
                  sessionId: ffi.sessionId,
                  value: '${blockInput.value ? 'un' : ''}block-input');
              blockInput.value = !blockInput.value;
            },
          );
        }));
      }

      // Quick toggle Adaptive / Original scale
      buttons.add(Obx(() {
        final isAdaptive = _viewStyleState.value == kRemoteViewStyleAdaptive;
        return _TvQuickIconButton(
          tooltip: translate(
              isAdaptive ? 'Scale adaptive' : 'Scale original'),
          icon: Icons.aspect_ratio_outlined,
          active: isAdaptive,
          onPressed: () async {
            final cur = await bind.sessionGetViewStyle(sessionId: ffi.sessionId);
            final next = cur == kRemoteViewStyleAdaptive
                ? kRemoteViewStyleOriginal
                : kRemoteViewStyleAdaptive;
            await bind.sessionSetViewStyle(
                sessionId: ffi.sessionId, value: next);
            _viewStyleState.value = next;
            ffi.canvasModel.updateViewStyle();
          },
        );
      }));

      // Mute / Audio toggle
      if (isDefaultConn && perms['audio'] != false) {
        buttons.add(Obx(() {
          final muted = _muteState.value;
          return _TvQuickIconButton(
            tooltip: translate('Mute'),
            icon: muted ? Icons.volume_off_outlined : Icons.volume_up_outlined,
            active: muted,
            onPressed: () async {
              await bind.sessionToggleOption(
                  sessionId: ffi.sessionId, value: 'disable-audio');
              _muteState.value = bind.sessionGetToggleOptionSync(
                  sessionId: ffi.sessionId, arg: 'disable-audio');
            },
          );
        }));
      }
    }

    return Row(
      mainAxisSize: MainAxisSize.min,
      children: buttons,
    );
  }

  Widget _buildRightUtilities(BuildContext context) {
    final recordingModel = Provider.of<RecordingModel>(context);
    final hideRecordingButton =
        bind.mainGetLocalOption(key: kOptionHideRecordingButton) == 'Y';
    final canRecord = !isWeb &&
        !hideRecordingButton &&
        (recordingModel.start || ffiModel.permissions['recording'] != false);

    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        if (isDefaultConn && isDesktop && pi.isSet.isTrue)
          _TvQuickIconButton(
            tooltip: translate('Transfer file'),
            icon: Icons.folder_open_outlined,
            onPressed: () => _connectWithToken(isFileTransfer: true),
          ),
        if (pi.isSet.isTrue)
          _TvQuickIconButton(
            key: _chatButtonKey,
            tooltip: translate('Text chat'),
            onPressed: _openTextChat,
            child: Stack(
              clipBehavior: Clip.none,
              children: [
                const Icon(Icons.chat_bubble_outline, size: 18),
                Positioned(
                  right: -4,
                  top: -4,
                  child: unreadMessageCountBuilder(
                    UnreadChatCountState.find(id),
                    size: 12,
                    fontSize: 8,
                  ),
                ),
              ],
            ),
          ),
        if (!isWeb &&
            pi.isSet.isTrue &&
            bind.mainGetBuildinOption(key: kOptionHideToolbarVoiceCall) != 'Y')
          Obx(() {
            final status = ffi.chatModel.voiceCallStatus.value;
            final isWaiting = status == VoiceCallStatus.waitingForResponse;
            final isConnected = status == VoiceCallStatus.connected;
            return _TvQuickIconButton(
              tooltip: translate(
                  isConnected || isWaiting ? 'Stop voice call' : 'Voice call'),
              icon: isConnected
                  ? Icons.phone_in_talk_outlined
                  : isWaiting
                      ? Icons.ring_volume_outlined
                      : Icons.call_outlined,
              active: isConnected,
              danger: isWaiting,
              onPressed: () {
                if (isConnected || isWaiting) {
                  bind.sessionCloseVoiceCall(sessionId: ffi.sessionId);
                } else {
                  bind.sessionRequestVoiceCall(sessionId: ffi.sessionId);
                }
              },
            );
          }),
        if (_canScreenshot && pi.isSet.isTrue)
          _TvQuickIconButton(
            tooltip: ffiModel.timerScreenshot != null
                ? '${translate('Taking screenshot')} ...'
                : translate('Take screenshot'),
            icon: Icons.camera_alt_outlined,
            onPressed: ffiModel.timerScreenshot != null ? null : _takeScreenshot,
          ),
        if (canRecord && pi.isSet.isTrue)
          _TvQuickIconButton(
            tooltip: translate(recordingModel.start
                ? 'Stop session recording'
                : 'Start session recording'),
            icon: recordingModel.start
                ? Icons.stop_circle_outlined
                : Icons.fiber_manual_record_outlined,
            danger: recordingModel.start,
            onPressed: () => recordingModel.toggle(),
          ),
        Obx(() => _TvQuickIconButton(
              tooltip: translate(stateGlobal.fullscreen.isTrue
                  ? 'Exit Fullscreen'
                  : 'Fullscreen'),
              icon: stateGlobal.fullscreen.isTrue
                  ? Icons.fullscreen_exit
                  : Icons.fullscreen,
              onPressed: () => _setFullscreen(!stateGlobal.fullscreen.value),
            )),
        _TvQuickIconButton(
          tooltip: translate('Collapse toolbar'),
          icon: Icons.keyboard_arrow_up,
          onPressed: () => widget.state.switchCollapse(ffi.sessionId),
        ),
        _TvQuickIconButton(
          tooltip: translate('Close'),
          icon: Icons.cancel_presentation_outlined,
          danger: true,
          onPressed: _closeSession,
        ),
      ],
    );
  }
}

class TeamViewerCollapsedToolbarHandle extends StatelessWidget {
  final String id;
  final FFI ffi;
  final ToolbarState state;

  const TeamViewerCollapsedToolbarHandle({
    Key? key,
    required this.id,
    required this.ffi,
    required this.state,
  }) : super(key: key);

  @override
  Widget build(BuildContext context) {
    return Obx(() {
      if (!state.initialized.value ||
          state.hide.value ||
          state.collapse.isFalse) {
        return const SizedBox.shrink();
      }

      final bgColor = Theme.of(context)
              .menuBarTheme
              .style
              ?.backgroundColor
              ?.resolve(MaterialState.values.toSet()) ??
          Theme.of(context).colorScheme.surface;
      final borderColor = _ToolbarTheme.borderColor(context);

      return Align(
        alignment: Alignment.topCenter,
        child: Material(
          elevation: _ToolbarTheme.elevation,
          shadowColor: MyTheme.color(context).shadow,
          color: bgColor,
          borderRadius: const BorderRadius.only(
            bottomLeft: Radius.circular(6),
            bottomRight: Radius.circular(6),
          ),
          child: Container(
            height: 22,
            decoration: BoxDecoration(
              border: Border(
                left: BorderSide(color: borderColor, width: 1),
                right: BorderSide(color: borderColor, width: 1),
                bottom: BorderSide(color: borderColor, width: 1),
              ),
              borderRadius: const BorderRadius.only(
                bottomLeft: Radius.circular(6),
                bottomRight: Radius.circular(6),
              ),
            ),
            padding: const EdgeInsets.symmetric(horizontal: 6),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Tooltip(
                  message: translate('Expand toolbar'),
                  child: InkWell(
                    borderRadius: BorderRadius.circular(4),
                    onTap: () => state.switchCollapse(ffi.sessionId),
                    child: const Padding(
                      padding: EdgeInsets.symmetric(horizontal: 6, vertical: 1),
                      child: Icon(Icons.keyboard_arrow_down, size: 18),
                    ),
                  ),
                ),
                Tooltip(
                  message: translate(stateGlobal.fullscreen.isTrue
                      ? 'Exit Fullscreen'
                      : 'Fullscreen'),
                  child: InkWell(
                    borderRadius: BorderRadius.circular(4),
                    onTap: () =>
                        stateGlobal.setFullscreen(!stateGlobal.fullscreen.value),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(
                          horizontal: 4, vertical: 1),
                      child: Icon(
                        stateGlobal.fullscreen.isTrue
                            ? Icons.fullscreen_exit
                            : Icons.fullscreen,
                        size: 16,
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      );
    });
  }
}

class _TvCtrlAltDelButton extends StatelessWidget {
  final String tooltip;
  final VoidCallback? onPressed;

  const _TvCtrlAltDelButton({
    Key? key,
    required this.tooltip,
    required this.onPressed,
  }) : super(key: key);

  @override
  Widget build(BuildContext context) {
    final fgColor = Theme.of(context).iconTheme.color;
    final borderColor =
        _ToolbarTheme.dividerColor(context) ?? _ToolbarTheme.borderColor(context);

    return Tooltip(
      message: tooltip,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 4),
        child: Material(
          color: Theme.of(context).hoverColor.withOpacity(0.5),
          borderRadius: BorderRadius.circular(4),
          child: InkWell(
            borderRadius: BorderRadius.circular(4),
            onTap: onPressed,
            child: Container(
              height: 26,
              padding: const EdgeInsets.symmetric(horizontal: 8),
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(4),
                border: Border.all(color: borderColor, width: 1),
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(Icons.keyboard_alt_outlined, size: 15, color: fgColor),
                  const SizedBox(width: 4),
                  Text(
                    'Ctrl+Alt+Del',
                    style: TextStyle(
                      fontSize: 11.5,
                      fontWeight: FontWeight.w600,
                      color: fgColor,
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _TvQuickIconButton extends StatelessWidget {
  final String tooltip;
  final IconData? icon;
  final Widget? child;
  final VoidCallback? onPressed;
  final bool active;
  final bool danger;

  const _TvQuickIconButton({
    Key? key,
    required this.tooltip,
    this.icon,
    this.child,
    required this.onPressed,
    this.active = false,
    this.danger = false,
  }) : super(key: key);

  @override
  Widget build(BuildContext context) {
    final defaultColor = Theme.of(context).iconTheme.color;
    final fgColor = onPressed == null
        ? defaultColor?.withOpacity(0.35)
        : danger
            ? _ToolbarTheme.redColor
            : active
                ? _ToolbarTheme.blueColor
                : defaultColor;

    final bgColor = active
        ? _ToolbarTheme.blueColor.withOpacity(0.12)
        : Colors.transparent;

    return Tooltip(
      message: tooltip,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 2),
        child: Material(
          color: bgColor,
          borderRadius: BorderRadius.circular(4),
          child: InkWell(
            borderRadius: BorderRadius.circular(4),
            onTap: onPressed,
            child: SizedBox(
              width: 28,
              height: 28,
              child: Center(
                child: IconTheme(
                  data: IconThemeData(color: fgColor, size: 18),
                  child: child ?? Icon(icon, size: 18, color: fgColor),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
