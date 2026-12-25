use std::{
    cell::{Cell, RefCell},
    collections::{HashMap, VecDeque},
    rc::{Rc, Weak},
};
use webview2_com::{Microsoft::Web::WebView2::Win32::*, *};
use windows::{
    Win32::{
        Foundation::{E_FAIL, E_INVALIDARG, HWND, LPARAM, LRESULT, RECT, WPARAM},
        System::Com::{COINIT_APARTMENTTHREADED, CoInitializeEx},
        UI::{
            Input::KeyboardAndMouse::SetFocus,
            Shell::{DefSubclassProc, SHCreateMemStream, SetWindowSubclass},
            WindowsAndMessaging::{
                CreateWindowExW, DestroyWindow, GetParent, HWND_MESSAGE, HWND_TOP, IsWindow, MoveWindow, SW_HIDE, SW_SHOWNA, SWP_NOACTIVATE, SWP_NOMOVE, SWP_NOSIZE, SetParent,
                SetWindowPos, ShowWindow, WINDOW_EX_STYLE, WM_LBUTTONDOWN, WM_PARENTNOTIFY, WM_RBUTTONDOWN, WS_CHILD, WS_CLIPCHILDREN,
            },
        },
    },
    core::{BOOL, HRESULT, HSTRING, Interface, PCWSTR, PWSTR, Result, w},
};

const TITLE_LIMIT: usize = 4096;

thread_local! {
    static APARTMENT: HRESULT = unsafe { CoInitializeEx(None, COINIT_APARTMENTTHREADED) };
    static PANES: RefCell<HashMap<usize, Weak<Page>>> = RefCell::default();
}

#[derive(Clone, Default)]
pub struct Options {
    pub folder: String,
    pub profile: String,
    pub private: bool,
    pub inspectable: bool,
    pub transparent: bool,
    pub schemes: Vec<String>,
}

#[derive(Clone, Debug, Default, PartialEq)]
pub struct Navigation {
    pub id: u64,
    pub url: String,
    pub kind: i32,
    pub user: bool,
    pub redirect: bool,
    pub body: bool,
    pub frame: bool,
}

#[derive(Clone, Copy, Debug, Default, PartialEq)]
pub struct Area {
    pub x: i32,
    pub y: i32,
    pub width: i32,
    pub height: i32,
}

pub struct Response {
    pub status: i32,
    pub headers: Vec<(String, String)>,
    pub body: Vec<u8>,
}

pub type Reply<T> = Box<dyn FnOnce(T)>;

pub enum Event {
    Committed(u64),
    Completed(u64, Option<i32>),
    Download,
    Address(String),
    Title(String),
    History(bool),
    Message { text: String, source: String, main: bool },
    Window { url: String, user: bool },
    Dialog { kind: i32, text: String, reply: Reply<bool> },
    Permission { kind: i32, reply: Reply<Option<bool>> },
    Resource { url: String, reply: Reply<Option<Response>> },
    Closed,
    Crashed { ended: bool },
    Focused(bool),
    Left { back: bool },
    Pressed { button: i32, x: i32, y: i32 },
}

pub trait Client {
    fn allows(&self, navigation: Navigation) -> bool;
    fn receive(&self, event: Event);
}

type Work = Box<dyn FnOnce(&Page, &ICoreWebView2)>;

pub struct Page {
    client: Box<dyn Client>,
    options: Options,
    pane: HWND,
    controller: RefCell<Option<ICoreWebView2Controller>>,
    waiting: RefCell<VecDeque<Work>>,
    scripts: Cell<usize>,
    focused: Cell<bool>,
    shown: Cell<bool>,
    opened: Cell<bool>,
    ended: Cell<bool>,
    closed: Cell<bool>,
}

fn string(read: impl FnOnce(*mut PWSTR) -> Result<()>) -> String {
    let mut text = PWSTR::null();
    match read(&mut text) {
        Ok(()) => take_pwstr(text),
        Err(_) => String::new(),
    }
}

fn flag(read: impl FnOnce(*mut BOOL) -> Result<()>) -> bool {
    let mut value = BOOL(0);
    read(&mut value).is_ok() && value.as_bool()
}

fn number(read: impl FnOnce(*mut u64) -> Result<()>) -> u64 {
    let mut value = 0;
    let _ = read(&mut value);
    value
}

pub fn available() -> bool {
    unsafe { !string(|version| GetAvailableCoreWebView2BrowserVersionString(PCWSTR::null(), version)).is_empty() }
}

pub fn header_lines(headers: &[(String, String)]) -> String {
    let clean = |text: &str| text.chars().filter(|letter| !letter.is_control()).collect::<String>();
    headers
        .iter()
        .filter(|(name, _)| !name.is_empty() && name.bytes().all(|byte| byte.is_ascii_alphanumeric() || b"-_".contains(&byte)))
        .map(|(name, value)| format!("{name}: {}\r\n", clean(value)))
        .collect()
}

impl Page {
    pub fn open(options: Options, client: Box<dyn Client>) -> Result<Rc<Self>> {
        APARTMENT.with(|status| status.ok())?;
        unsafe {
            let pane = CreateWindowExW(
                WINDOW_EX_STYLE(0),
                w!("STATIC"),
                PCWSTR::null(),
                WS_CHILD | WS_CLIPCHILDREN,
                0,
                0,
                0,
                0,
                Some(HWND_MESSAGE),
                None,
                None,
                None,
            )?;
            let page = Rc::new(Self {
                client,
                options,
                pane,
                controller: RefCell::default(),
                waiting: RefCell::default(),
                scripts: Cell::default(),
                focused: Cell::default(),
                shown: Cell::default(),
                opened: Cell::default(),
                ended: Cell::default(),
                closed: Cell::default(),
            });
            PANES.with_borrow_mut(|panes| panes.insert(pane.0 as usize, Rc::downgrade(&page)));
            SetWindowSubclass(pane, Some(notice), 1, 0).ok()?;
            page.create()?;
            page.opened.set(true);
            if page.ended.get() { Err(E_FAIL.into()) } else { Ok(page) }
        }
    }

    unsafe fn create(self: &Rc<Self>) -> Result<()> {
        unsafe {
            let settings = CoreWebView2EnvironmentOptions::default();
            let schemes = self.options.schemes.iter().map(|scheme| {
                let registration = CoreWebView2CustomSchemeRegistration::new(scheme.clone());
                registration.set_treat_as_secure(true);
                registration.set_has_authority_component(true);
                registration.set_allowed_origins(vec![format!("{scheme}://*")]);
                Some(registration.into())
            });
            settings.set_scheme_registrations(schemes.collect());
            let settings: ICoreWebView2EnvironmentOptions = settings.into();
            let page = Rc::downgrade(self);
            let created = CreateCoreWebView2EnvironmentCompletedHandler::create(Box::new(move |status, environment| {
                let Some(page) = page.upgrade() else { return Ok(()) };
                if status.and_then(|()| page.attach(&environment.ok_or(E_FAIL)?)).is_err() {
                    page.fail();
                }
                Ok(())
            }));
            CreateCoreWebView2EnvironmentWithOptions(PCWSTR::null(), &HSTRING::from(&self.options.folder), &settings, &created)
        }
    }

    unsafe fn attach(self: &Rc<Self>, environment: &ICoreWebView2Environment) -> Result<()> {
        unsafe {
            let maker: ICoreWebView2Environment10 = environment.cast()?;
            let options = maker.CreateCoreWebView2ControllerOptions()?;
            options.SetIsInPrivateModeEnabled(self.options.private)?;
            if !self.options.profile.is_empty() {
                options.SetProfileName(&HSTRING::from(&self.options.profile))?;
            }
            let (page, environment) = (Rc::downgrade(self), environment.clone());
            let created = CreateCoreWebView2ControllerCompletedHandler::create(Box::new(move |status, controller| {
                let page = page.upgrade().filter(|page| !page.closed.get());
                match (page, status.and(controller.ok_or_else(|| E_FAIL.into()))) {
                    (Some(page), Ok(controller)) => {
                        if page.start(&environment, controller).is_err() {
                            page.fail();
                        }
                    }
                    (Some(page), Err(_)) => page.fail(),
                    (None, Ok(controller)) => controller.Close()?,
                    (None, Err(_)) => {}
                }
                Ok(())
            }));
            maker.CreateCoreWebView2ControllerWithOptions(self.pane, &options, &created)
        }
    }

    unsafe fn start(self: &Rc<Self>, environment: &ICoreWebView2Environment, controller: ICoreWebView2Controller) -> Result<()> {
        unsafe {
            *self.controller.borrow_mut() = Some(controller.clone());
            let web = controller.CoreWebView2()?;
            let mut private = BOOL(0);
            web.cast::<ICoreWebView2_13>()?.Profile()?.IsInPrivateModeEnabled(&mut private)?;
            if private.as_bool() != self.options.private {
                return Err(E_FAIL.into());
            }
            if self.options.transparent {
                controller.cast::<ICoreWebView2Controller2>()?.SetDefaultBackgroundColor(COREWEBVIEW2_COLOR::default())?;
            }
            self.settle(&web)?;
            self.watch(&web)?;
            self.follow(&controller)?;
            self.answer(environment, &web)?;
            self.flush();
            Ok(())
        }
    }

    unsafe fn follow(self: &Rc<Self>, controller: &ICoreWebView2Controller) -> Result<()> {
        unsafe {
            let mut token = 0;
            for focused in [true, false] {
                let page = Rc::downgrade(self);
                let changed = FocusChangedEventHandler::create(Box::new(move |_, _| {
                    if let Some(page) = live(&page) {
                        page.focused.set(focused);
                        page.client.receive(Event::Focused(focused));
                    }
                    Ok(())
                }));
                if focused { controller.add_GotFocus(&changed, &mut token)? } else { controller.add_LostFocus(&changed, &mut token)? }
            }
            let page = Rc::downgrade(self);
            let leaving = MoveFocusRequestedEventHandler::create(Box::new(move |_, args| {
                let args = args.ok_or(E_INVALIDARG)?;
                let mut reason = COREWEBVIEW2_MOVE_FOCUS_REASON_PROGRAMMATIC;
                args.Reason(&mut reason)?;
                args.SetHandled(true)?;
                tell(&page, Event::Left { back: reason == COREWEBVIEW2_MOVE_FOCUS_REASON_PREVIOUS });
                Ok(())
            }));
            controller.add_MoveFocusRequested(&leaving, &mut token)
        }
    }

    unsafe fn settle(&self, web: &ICoreWebView2) -> Result<()> {
        unsafe {
            let settings = web.Settings()?;
            settings.SetAreDevToolsEnabled(self.options.inspectable)?;
            settings.SetAreDefaultScriptDialogsEnabled(false)?;
            settings.SetIsStatusBarEnabled(false)?;
            settings.SetIsBuiltInErrorPageEnabled(false)?;
            settings.SetAreHostObjectsAllowed(false)?;
            settings.cast::<ICoreWebView2Settings3>()?.SetAreBrowserAcceleratorKeysEnabled(self.options.inspectable)?;
            let forms: ICoreWebView2Settings4 = settings.cast()?;
            forms.SetIsPasswordAutosaveEnabled(false)?;
            forms.SetIsGeneralAutofillEnabled(false)
        }
    }

    unsafe fn watch(self: &Rc<Self>, web: &ICoreWebView2) -> Result<()> {
        unsafe {
            let mut token = 0;
            for frame in [false, true] {
                let page = Rc::downgrade(self);
                let starting = NavigationStartingEventHandler::create(Box::new(move |_, args| {
                    let args = args.ok_or(E_INVALIDARG)?;
                    let mut kind = COREWEBVIEW2_NAVIGATION_KIND_NEW_DOCUMENT;
                    if let Ok(args) = args.cast::<ICoreWebView2NavigationStartingEventArgs3>() {
                        args.NavigationKind(&mut kind)?;
                    }
                    let navigation = Navigation {
                        id: number(|id| args.NavigationId(id)),
                        url: string(|url| args.Uri(url)),
                        kind: kind.0,
                        user: flag(|user| args.IsUserInitiated(user)),
                        redirect: flag(|redirect| args.IsRedirected(redirect)),
                        body: args.RequestHeaders().is_ok_and(|headers| flag(|found| headers.Contains(w!("Content-Type"), found))),
                        frame,
                    };
                    let allowed = live(&page).is_some_and(|page| page.client.allows(navigation));
                    args.SetCancel(!allowed)
                }));
                if frame {
                    web.add_FrameNavigationStarting(&starting, &mut token)?;
                } else {
                    web.add_NavigationStarting(&starting, &mut token)?;
                }
            }
            let page = Rc::downgrade(self);
            web.add_ContentLoading(
                &ContentLoadingEventHandler::create(Box::new(move |_, args| {
                    let args = args.ok_or(E_INVALIDARG)?;
                    if !flag(|error| args.IsErrorPage(error)) {
                        tell(&page, Event::Committed(number(|id| args.NavigationId(id))));
                    }
                    Ok(())
                })),
                &mut token,
            )?;
            let page = Rc::downgrade(self);
            web.add_NavigationCompleted(
                &NavigationCompletedEventHandler::create(Box::new(move |_, args| {
                    let args = args.ok_or(E_INVALIDARG)?;
                    let mut status = COREWEBVIEW2_WEB_ERROR_STATUS::default();
                    args.WebErrorStatus(&mut status)?;
                    let status = (!flag(|done| args.IsSuccess(done))).then_some(status.0);
                    tell(&page, Event::Completed(number(|id| args.NavigationId(id)), status));
                    Ok(())
                })),
                &mut token,
            )?;
            let page = Rc::downgrade(self);
            web.add_SourceChanged(
                &SourceChangedEventHandler::create(Box::new(move |web, args| {
                    if !flag(|new| args.as_ref().map_or(Ok(()), |args| args.IsNewDocument(new))) {
                        tell(&page, Event::Address(string(|url| web.ok_or(E_INVALIDARG)?.Source(url))));
                    }
                    Ok(())
                })),
                &mut token,
            )?;
            let page = Rc::downgrade(self);
            web.add_DocumentTitleChanged(
                &DocumentTitleChangedEventHandler::create(Box::new(move |web, _| {
                    let title = string(|title| web.ok_or(E_INVALIDARG)?.DocumentTitle(title));
                    tell(&page, Event::Title(title.chars().take(TITLE_LIMIT).collect()));
                    Ok(())
                })),
                &mut token,
            )?;
            let page = Rc::downgrade(self);
            web.add_HistoryChanged(
                &HistoryChangedEventHandler::create(Box::new(move |web, _| {
                    tell(&page, Event::History(flag(|back| web.ok_or(E_INVALIDARG)?.CanGoBack(back))));
                    Ok(())
                })),
                &mut token,
            )?;
            let page = Rc::downgrade(self);
            web.add_WebMessageReceived(
                &WebMessageReceivedEventHandler::create(Box::new(move |_, args| hear(&page, args, true))),
                &mut token,
            )?;
            let page = Rc::downgrade(self);
            web.add_WindowCloseRequested(
                &WindowCloseRequestedEventHandler::create(Box::new(move |_, _| {
                    tell(&page, Event::Closed);
                    Ok(())
                })),
                &mut token,
            )?;
            let page = Rc::downgrade(self);
            web.add_ProcessFailed(
                &ProcessFailedEventHandler::create(Box::new(move |_, args| {
                    let mut kind = COREWEBVIEW2_PROCESS_FAILED_KIND::default();
                    args.ok_or(E_INVALIDARG)?.ProcessFailedKind(&mut kind)?;
                    match kind {
                        COREWEBVIEW2_PROCESS_FAILED_KIND_BROWSER_PROCESS_EXITED => {
                            if let Some(page) = live(&page) {
                                page.fail();
                            }
                        }
                        COREWEBVIEW2_PROCESS_FAILED_KIND_RENDER_PROCESS_EXITED => tell(&page, Event::Crashed { ended: false }),
                        _ => {}
                    }
                    Ok(())
                })),
                &mut token,
            )?;
            let page = Rc::downgrade(self);
            web.cast::<ICoreWebView2_4>()?.add_FrameCreated(
                &FrameCreatedEventHandler::create(Box::new(move |_, args| {
                    let frame: ICoreWebView2Frame2 = args.ok_or(E_INVALIDARG)?.Frame()?.cast()?;
                    let page = page.clone();
                    frame.add_WebMessageReceived(&FrameWebMessageReceivedEventHandler::create(Box::new(move |_, args| hear(&page, args, false))), &mut 0)
                })),
                &mut token,
            )
        }
    }

    unsafe fn answer(self: &Rc<Self>, environment: &ICoreWebView2Environment, web: &ICoreWebView2) -> Result<()> {
        unsafe {
            let mut token = 0;
            let page = Rc::downgrade(self);
            web.add_NewWindowRequested(
                &NewWindowRequestedEventHandler::create(Box::new(move |_, args| {
                    let args = args.ok_or(E_INVALIDARG)?;
                    args.SetHandled(true)?;
                    tell(&page, Event::Window { url: string(|url| args.Uri(url)), user: flag(|user| args.IsUserInitiated(user)) });
                    Ok(())
                })),
                &mut token,
            )?;
            let page = Rc::downgrade(self);
            web.cast::<ICoreWebView2_4>()?.add_DownloadStarting(
                &DownloadStartingEventHandler::create(Box::new(move |_, args| {
                    let args = args.ok_or(E_INVALIDARG)?;
                    args.SetCancel(true)?;
                    args.SetHandled(true)?;
                    tell(&page, Event::Download);
                    Ok(())
                })),
                &mut token,
            )?;
            web.cast::<ICoreWebView2_10>()?.add_BasicAuthenticationRequested(
                &BasicAuthenticationRequestedEventHandler::create(Box::new(|_, args| args.ok_or(E_INVALIDARG)?.SetCancel(true))),
                &mut token,
            )?;
            web.cast::<ICoreWebView2_18>()?.add_LaunchingExternalUriScheme(
                &LaunchingExternalUriSchemeEventHandler::create(Box::new(|_, args| args.ok_or(E_INVALIDARG)?.SetCancel(true))),
                &mut token,
            )?;
            let page = Rc::downgrade(self);
            web.add_ScriptDialogOpening(
                &ScriptDialogOpeningEventHandler::create(Box::new(move |_, args| {
                    let args = args.ok_or(E_INVALIDARG)?;
                    let mut kind = COREWEBVIEW2_SCRIPT_DIALOG_KIND::default();
                    args.Kind(&mut kind)?;
                    let (text, wait) = (string(|text| args.Message(text)), args.GetDeferral()?);
                    let reply = Box::new(move |accepted: bool| {
                        if accepted {
                            let _ = args.Accept();
                        }
                        let _ = wait.Complete();
                    });
                    tell(&page, Event::Dialog { kind: kind.0, text, reply });
                    Ok(())
                })),
                &mut token,
            )?;
            let page = Rc::downgrade(self);
            web.add_PermissionRequested(
                &PermissionRequestedEventHandler::create(Box::new(move |_, args| {
                    let args = args.ok_or(E_INVALIDARG)?;
                    args.cast::<ICoreWebView2PermissionRequestedEventArgs3>()?.SetSavesInProfile(false)?;
                    args.SetState(COREWEBVIEW2_PERMISSION_STATE_DENY)?;
                    let mut kind = COREWEBVIEW2_PERMISSION_KIND::default();
                    args.PermissionKind(&mut kind)?;
                    let wait = args.GetDeferral()?;
                    let reply = Box::new(move |answer: Option<bool>| {
                        let _ = args.SetState(match answer {
                            Some(true) => COREWEBVIEW2_PERMISSION_STATE_ALLOW,
                            Some(false) => COREWEBVIEW2_PERMISSION_STATE_DENY,
                            None => COREWEBVIEW2_PERMISSION_STATE_DEFAULT,
                        });
                        let _ = wait.Complete();
                    });
                    tell(&page, Event::Permission { kind: kind.0, reply });
                    Ok(())
                })),
                &mut token,
            )?;
            for scheme in &self.options.schemes {
                web.AddWebResourceRequestedFilter(&HSTRING::from(format!("{scheme}:*")), COREWEBVIEW2_WEB_RESOURCE_CONTEXT_ALL)?;
            }
            let (page, environment) = (Rc::downgrade(self), environment.clone());
            web.add_WebResourceRequested(
                &WebResourceRequestedEventHandler::create(Box::new(move |_, args| {
                    let args = args.ok_or(E_INVALIDARG)?;
                    let (url, wait, environment) = (string(|url| args.Request()?.Uri(url)), args.GetDeferral()?, environment.clone());
                    let reply = Box::new(move |response: Option<Response>| {
                        let response = response.unwrap_or(Response { status: 502, headers: Vec::new(), body: Vec::new() });
                        let body = SHCreateMemStream(Some(&response.body));
                        let headers = HSTRING::from(header_lines(&response.headers));
                        let _ = environment.CreateWebResourceResponse(body.as_ref(), response.status, w!(""), &headers).and_then(|response| args.SetResponse(&response));
                        let _ = wait.Complete();
                    });
                    tell(&page, Event::Resource { url, reply });
                    Ok(())
                })),
                &mut token,
            )
        }
    }

    fn fail(&self) {
        self.waiting.borrow_mut().clear();
        if !self.ended.replace(true) && self.opened.get() && !self.closed.get() {
            self.client.receive(Event::Crashed { ended: true });
        }
    }

    fn web(&self) -> Option<ICoreWebView2> {
        self.controller.borrow().as_ref().and_then(|controller| unsafe { controller.CoreWebView2().ok() })
    }

    fn flush(&self) {
        while self.scripts.get() == 0
            && let Some(web) = self.web()
            && let Some(work) = {
                let next = self.waiting.borrow_mut().pop_front();
                next
            }
        {
            work(self, &web);
        }
    }

    fn enqueue(&self, work: impl FnOnce(&Page, &ICoreWebView2) + 'static) {
        if !self.closed.get() && !self.ended.get() {
            self.waiting.borrow_mut().push_back(Box::new(work));
            self.flush();
        }
    }

    pub fn add_script(self: &Rc<Self>, source: &str) {
        let (source, page) = (HSTRING::from(source), Rc::downgrade(self));
        self.enqueue(move |this, web| {
            this.scripts.set(this.scripts.get() + 1);
            let added = AddScriptToExecuteOnDocumentCreatedCompletedHandler::create(Box::new(move |status, _| {
                if let Some(page) = live(&page) {
                    page.scripts.set(page.scripts.get() - 1);
                    if status.is_ok() { page.flush() } else { page.fail() }
                }
                Ok(())
            }));
            if unsafe { web.AddScriptToExecuteOnDocumentCreated(&source, &added) }.is_err() {
                this.fail();
            }
        });
    }

    pub fn navigate(&self, url: &str) {
        let url = HSTRING::from(url);
        self.enqueue(move |page, web| {
            if unsafe { web.Navigate(&url) }.is_err() {
                page.client.receive(Event::Crashed { ended: false });
            }
        });
    }

    pub fn reload(&self) {
        self.enqueue(|_, web| {
            let _ = unsafe { web.Reload() };
        });
    }

    pub fn stop(&self) {
        self.enqueue(|_, web| {
            let _ = unsafe { web.Stop() };
        });
    }

    pub fn call(&self, method: &str, parameters: &str, reply: impl FnOnce(Option<String>) + 'static) {
        let (method, parameters) = (HSTRING::from(method), HSTRING::from(parameters));
        self.enqueue(move |_, web| {
            let answered = CallDevToolsProtocolMethodCompletedHandler::create(Box::new(move |status, answer| {
                reply(status.is_ok().then_some(answer));
                Ok(())
            }));
            let _ = unsafe { web.CallDevToolsProtocolMethod(&method, &parameters, &answered) };
        });
    }

    pub fn set_background(&self, red: u8, green: u8, blue: u8) {
        if !self.options.transparent {
            self.enqueue(move |page, _| {
                let color = COREWEBVIEW2_COLOR { A: 255, R: red, G: green, B: blue };
                if let Some(controller) = &*page.controller.borrow() {
                    let _ = controller.cast::<ICoreWebView2Controller2>().and_then(|controller| unsafe { controller.SetDefaultBackgroundColor(color) });
                }
            });
        }
    }

    pub fn place(&self, window: u64, area: Area, clip: Area) {
        if self.closed.get() {
            return;
        }
        if !unsafe { IsWindow(Some(self.pane)) }.as_bool() {
            return self.fail();
        }
        unsafe {
            let _ = SetParent(self.pane, Some(HWND(window as _)));
            let _ = MoveWindow(self.pane, clip.x, clip.y, clip.width, clip.height, false);
            let _ = SetWindowPos(self.pane, Some(HWND_TOP), 0, 0, 0, 0, SWP_NOACTIVATE | SWP_NOMOVE | SWP_NOSIZE);
            let _ = ShowWindow(self.pane, SW_SHOWNA);
        }
        self.shown.set(true);
        let (left, top) = (area.x - clip.x, area.y - clip.y);
        self.show(true, Some(RECT { left, top, right: left + area.width, bottom: top + area.height }));
    }

    pub fn moved(&self) {
        if self.shown.get() {
            self.show(true, None);
        }
    }

    pub fn focus(&self, step: i32) {
        self.enqueue(move |page, _| {
            if let Some(controller) = &*page.controller.borrow() {
                let reason = match step {
                    1 => COREWEBVIEW2_MOVE_FOCUS_REASON_NEXT,
                    -1 => COREWEBVIEW2_MOVE_FOCUS_REASON_PREVIOUS,
                    _ => COREWEBVIEW2_MOVE_FOCUS_REASON_PROGRAMMATIC,
                };
                let _ = unsafe { controller.MoveFocus(reason) };
            }
        });
    }

    pub fn unfocus(&self) {
        if self.focused.replace(false) {
            let _ = unsafe { GetParent(self.pane).and_then(|window| SetFocus(Some(window))) };
        }
    }

    pub fn hide(&self) {
        if !self.closed.get() {
            self.shown.set(false);
            self.unfocus();
            unsafe {
                let _ = ShowWindow(self.pane, SW_HIDE);
                let _ = SetParent(self.pane, Some(HWND_MESSAGE));
            }
            self.show(false, None);
        }
    }

    fn show(&self, visible: bool, bounds: Option<RECT>) {
        self.enqueue(move |page, _| {
            if let Some(controller) = &*page.controller.borrow() {
                unsafe {
                    if let Some(bounds) = bounds {
                        let _ = controller.SetBounds(bounds);
                    }
                    let _ = controller.SetIsVisible(visible);
                    let _ = controller.NotifyParentWindowPositionChanged();
                }
            }
        });
    }

    pub fn clear_cache(&self, done: impl FnOnce() + 'static) {
        self.enqueue(move |_, web| {
            let cleared = ClearBrowsingDataCompletedHandler::create(Box::new(move |_| {
                done();
                Ok(())
            }));
            let _ = unsafe {
                web.cast::<ICoreWebView2_13>()
                    .and_then(|web| web.Profile())
                    .and_then(|profile| profile.cast::<ICoreWebView2Profile2>())
                    .and_then(|profile| profile.ClearBrowsingData(COREWEBVIEW2_BROWSING_DATA_KINDS_DISK_CACHE, &cleared))
            };
        });
    }

    pub fn close(&self) {
        if self.closed.replace(true) {
            return;
        }
        self.unfocus();
        let _ = PANES.try_with(|panes| panes.borrow_mut().remove(&(self.pane.0 as usize)));
        self.waiting.borrow_mut().clear();
        let controller = self.controller.borrow_mut().take();
        unsafe {
            if let Some(controller) = controller {
                let _ = controller.Close();
            }
            let _ = DestroyWindow(self.pane);
        }
    }
}

impl Drop for Page {
    fn drop(&mut self) {
        self.close();
    }
}

unsafe extern "system" fn notice(pane: HWND, message: u32, first: WPARAM, second: LPARAM, _: usize, _: usize) -> LRESULT {
    if message == WM_PARENTNOTIFY {
        let button = match first.0 as u32 & 0xffff {
            WM_LBUTTONDOWN => Some(0),
            WM_RBUTTONDOWN => Some(1),
            _ => None,
        };
        let page = PANES.try_with(|panes| panes.borrow().get(&(pane.0 as usize)).cloned()).ok().flatten();
        if let (Some(button), Some(page)) = (button, page) {
            let [x, y] = [second.0, second.0 >> 16].map(|side| i32::from(side as i16));
            tell(&page, Event::Pressed { button, x, y });
        }
    }
    unsafe { DefSubclassProc(pane, message, first, second) }
}

fn live(page: &Weak<Page>) -> Option<Rc<Page>> {
    page.upgrade().filter(|page| !page.closed.get())
}

fn tell(page: &Weak<Page>, event: Event) {
    if let Some(page) = live(page) {
        page.client.receive(event);
    }
}

fn hear(page: &Weak<Page>, args: Option<ICoreWebView2WebMessageReceivedEventArgs>, main: bool) -> Result<()> {
    let args = args.ok_or(E_INVALIDARG)?;
    let (text, source) = unsafe { (string(|text| args.TryGetWebMessageAsString(text)), string(|source| args.Source(source))) };
    tell(page, Event::Message { text, source, main });
    Ok(())
}
