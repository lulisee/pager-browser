import Foundation
import WebKit

/// 所有注入页面的脚本集中在此，使用 raw multiline string 避免转义出错
enum JSAssets {

    /// ALook 风格夜间模式：优先使用网站自身 color-scheme，再对常见页面做低侵入深色适配
    static let nightModeCSS = #"""
    (function(){
      if(!document.documentElement) return;
      document.documentElement.style.colorScheme = 'dark';
      var css = [
        'html,body{background:#1c1c1e !important;color:#e5e5ea !important;}',
        'body *:not(img):not(video):not(canvas):not(iframe):not(svg):not(path){background-color:transparent !important;}',
        'a{color:#8db4ff !important;}',
        'h1,h2,h3,h4,h5,h6,strong,b{color:#f2f2f7 !important;}',
        'input,textarea,select{background:#2c2c2e !important;color:#f2f2f7 !important;border-color:#48484a !important;}',
        'pre,code{background:#2c2c2e !important;color:#f2f2f7 !important;}',
        'table,th,td{border-color:#48484a !important;}'
      ].join('\n');
      var s = document.getElementById('pager-night-css');
      if(!s){ s = document.createElement('style'); s.id='pager-night-css'; document.head.appendChild(s); }
      s.textContent = css;
    })();
    """#

    /// Bing 桌面版移动化排版：隐藏侧栏/广告，把结果列表收窄为单列
    static let bingMobileCSS = #"""
    (function(){
      if(!document.head) return;
      var css = [
        '#b_header{padding:6px 10px !important;min-height:0 !important;background:#fff !important;}',
        '#b_header .b_logo{transform:scale(.82);transform-origin:left center;}',
        '#b_sidebar,#b_context,#b_rich,#b_ans,#billboard,#b_pole,.b_ad,.b_adTop,.b_adBottom,.b_adsPIContainer,.b_adBorder,.sb_tbhlp,.b_moreLink,#b_footer{display:none !important;}',
        '#b_content,#b_results{width:100% !important;max-width:100% !important;margin:0 !important;padding:0 12px 24px 12px !important;box-sizing:border-box !important;}',
        '#b_results>li.b_algo{padding:14px 0 !important;margin:0 !important;border-bottom:1px solid #eceff3 !important;}',
        '#b_results .b_algo h2{font-size:18px !important;line-height:1.32 !important;margin:0 0 6px 0 !important;}',
        '#b_results .b_algo .b_caption p{font-size:15px !important;line-height:1.5 !important;margin:0 !important;}',
        '#b_results .b_algo .b_attribution{font-size:12px !important;margin-top:6px !important;}',
        '#sb_form{width:100% !important;max-width:100% !important;}',
        'body{font-size:15px !important;-webkit-text-size-adjust:100% !important;overflow-x:hidden !important;}',
        '.b_hide{display:none !important;}'
      ].join('\n');
      var s = document.getElementById('pager-mobile-css');
      if(!s){ s = document.createElement('style'); s.id='pager-mobile-css'; document.head.appendChild(s); }
      s.textContent = css;
    })();
    """#

    /// 隐藏 Bing 页面自带的「上一页 / 下一页」（桌面版 `.b_widePag/.sb_pag` 与移动版大圆角按钮），
    /// 统一由 App 底部翻页栏接管，避免出现两套分页；关闭底部翻页时本脚本不注入，保留页面原生分页。
    static let bingHidePaginationJS = #"""
    (function(){
      if(window.__pagerHidePagReady) return;
      window.__pagerHidePagReady = true;
      function applyStyle(){
        var css = '.b_widePag,.sb_pag,.b_pag,.b_pager,#b_pager,.b_fpage{display:none !important;}';
        var s = document.getElementById('pager-hide-pag');
        if(!s){
          s = document.createElement('style');
          s.id = 'pager-hide-pag';
          (document.head || document.documentElement).appendChild(s);
        }
        s.textContent = css;
      }
      function inResultArea(e){
        try{
          return !!(e.closest && e.closest('#b_results li.b_algo, #b_results .b_ans, #b_context, #b_sidebar, #b_header'));
        }catch(err){ return false; }
      }
      function inPagerContext(e){
        var p = e, i = 0;
        while(p && i < 5){
          var c = (typeof p.className === 'string' ? p.className : '') + ' ' + (p.id || '');
          if(/pag|next|prev/i.test(c)) return true;
          p = p.parentElement;
          i++;
        }
        var al = (e.getAttribute('aria-label') || '') + ' ' + (e.getAttribute('title') || '');
        return /下一页|上一页|next page|previous page/i.test(al);
      }
      function hideNode(e){
        if(!e || !e.style || e.__pagerHidden) return;
        e.__pagerHidden = true;
        e.style.setProperty('display', 'none', 'important');
        var p = e.parentElement;
        if(p){
          var pc = (typeof p.className === 'string' ? p.className : '') + ' ' + (p.id || '');
          if(p.tagName === 'LI' || /pag/i.test(pc)){
            p.style.setProperty('display', 'none', 'important');
          }
        }
      }
      function sweep(){
        applyStyle();
        var fixed = document.querySelectorAll('.b_widePag,.sb_pag,.b_pag,.b_pager,#b_pager,.b_fpage');
        for(var i = 0; i < fixed.length; i++) hideNode(fixed[i]);
        var cands = document.querySelectorAll('a,button,[role="button"]');
        for(var j = 0; j < cands.length; j++){
          var e = cands[j];
          if(e.__pagerHidden || inResultArea(e)) continue;
          var t = (e.textContent || '').replace(/\s+/g, '').trim();
          if(!t || t.length > 14) continue;
          var hit = /^(下一页|下页)(›|>|»)*$/i.test(t) ||
                    /^(上一页|上页)(‹|<|«)*$/i.test(t) ||
                    /^next(page)?[>›»]*$/i.test(t) ||
                    /^prev(ious)?(page)?[<‹«]*$/i.test(t);
          if(!hit || !inPagerContext(e)) continue;
          hideNode(e);
        }
      }
      var timer = null;
      function schedule(){
        if(timer) return;
        timer = setTimeout(function(){ timer = null; sweep(); }, 200);
      }
      sweep();
      try{
        var mo = new MutationObserver(schedule);
        mo.observe(document.documentElement, {childList:true, subtree:true});
        // 移动版分页按钮由脚本后渲染，观察一段时间后断开，避免长期占用 CPU
        setTimeout(function(){ mo.disconnect(); sweep(); }, 45000);
      }catch(err){}
    })();
    """#

    /// 仅在 csdn.net 注入：定时清理登录弹窗与遮罩，恢复页面滚动
    static let csdnBlockJS = #"""
    (function(){
      if(window.__pagerCsdnTimer) return;
      var SEL = [
        '.login-modal','#login-modal','.modal-login','.login-dialog','.login_box',
        '[class*="login-modal"]','[class*="login-dialog"]','[class*="login_pop"]',
        '[id*="loginModal"]','[id*="loginBox"]','.passport-login','.csdn-login',
        '.passport-login-container','#passportbox','.login-box','.login-container',
        '.login-mask','.modal-mask','.mask-login','.mask'
      ].join(',');
      function kill(){
        try{
          var nodes = document.querySelectorAll(SEL);
          for(var i=0;i<nodes.length;i++){
            var e = nodes[i];
            if(!e || !e.parentNode) continue;
            var cls = String(e.className||'') + ' ' + String(e.id||'');
            if(/login|passport|modal|mask/i.test(cls)){
              e.style.setProperty('display','none','important');
              e.style.setProperty('visibility','hidden','important');
            }
          }
          document.body.style.overflow = '';
          document.documentElement.style.overflow = '';
        }catch(err){}
      }
      window.__pagerCsdnTimer = setInterval(kill, 500);
      document.addEventListener('DOMContentLoaded', kill);
      kill();
    })();
    """#

    /// 仅在 zhihu.com 注入：清理登录/注册弹窗、遮罩与「打开知乎 App」浮层，不误伤顶栏登录按钮
    static let zhihuBlockJS = #"""
    (function(){
      if(window.__pagerZhihuTimer) return;
      var SEL = [
        '.LoginModal','[class*="LoginModal"]','[class*="loginModal"]',
        '[class*="LoginDialog"]','[class*="login-dialog"]','[class*="signInModal"]',
        '.login-modal','.login-dialog','.Modal-backdrop','.Modal-wrapper',
        '[data-za-detail-view-path-module*="Login"]','.AppBanner',
        '[class*="downloadApp"]','[class*="app-download"]','.OpenAppBanner'
      ].join(',');
      function isLoginLike(e){
        var cls = String(e.className||'') + ' ' + String(e.id||'');
        var txt = String(e.innerText||'').slice(0, 400);
        if(/downloadApp|app-download|AppBanner|OpenAppBanner/i.test(cls)) return true;
        if(/login|sign|modal|dialog/i.test(cls) && /登录|注册|Log in|Sign in|打开知乎/i.test(txt)) return true;
        return false;
      }
      function kill(){
        try{
          var nodes = document.querySelectorAll(SEL);
          for(var i=0;i<nodes.length;i++){
            var e = nodes[i];
            if(!e || !e.parentNode) continue;
            if(isLoginLike(e)){
              e.style.setProperty('display','none','important');
              e.style.setProperty('visibility','hidden','important');
            }
          }
          // 兜底：全屏 fixed 遮罩里若包含登录表单，一并隐藏
          var fixeds = document.querySelectorAll('div[style*="position: fixed"],div[style*="position:fixed"]');
          for(var j=0;j<fixeds.length && j<40;j++){
            var f = fixeds[j];
            if(!f.parentNode) continue;
            var t = String(f.innerText||'').slice(0,300);
            if(/登录|注册|打开知乎 App/i.test(t) && /登录|注册|密码|验证码|手机号/i.test(t) && t.length < 220){
              f.style.setProperty('display','none','important');
            }
          }
          document.body.style.overflow = '';
          document.documentElement.style.overflow = '';
        }catch(err){}
      }
      window.__pagerZhihuTimer = setInterval(kill, 500);
      document.addEventListener('DOMContentLoaded', kill);
      kill();
    })();
    """#

    /// 国内外广告平台容器隐藏（网络层域名拦截由 WKContentRuleList 负责）
    static let adBlockCSS = #"""
    (function(){
      if(!document.head || window.__pagerAdBlockCSS) return;
      window.__pagerAdBlockCSS = true;
      var s = document.createElement('style');
      s.id = 'pager-adblock-css';
      s.textContent = [
        'ins.adsbygoogle,.adsbygoogle,[data-ad-client],',
        '[class*="advertisement"],[class*="advertising"],[class*="ad-banner"],[class*="ad-container"],',
        '[class*="ad-wrapper"],[class*="ad-slot"],[class*="sponsor-ad"],[class*="popup-ad"],',
        '[id*="google_ads"],[id*="div-gpt-ad"],[id*="baidu_ad"],[id*="gdt_ad"],',
        '.cpro-ad,.gdt-ad,.toutiao-ad,.csj-ad,.bytedance-ad,.adbox,.ad-wrap',
        '{display:none !important;visibility:hidden !important;}'
      ].join(' ');
      document.head.appendChild(s);
    })();
    """#

    /// 扫描网页视频，给视频加「独立播放」角标，并把视频清单上报到原生
    static let videoScanJS = #"""
    (function(){
      if(window.__pagerVideoScanInstalled){
        if(typeof window.__pagerVideoScan === 'function'){
          try{ window.__pagerVideoScan(); }catch(e){}
        }
        return;
      }
      window.__pagerVideoScanInstalled = true;
      function post(obj){
        try{
          if(window.webkit && window.webkit.messageHandlers && window.webkit.messageHandlers.pagerBridge){
            window.webkit.messageHandlers.pagerBridge.postMessage(obj);
          }
        }catch(e){}
      }
      function abs(raw){
        try{
          var u = new URL(raw, location.href);
          if(u.protocol === 'http:' || u.protocol === 'https:') return u.href;
        }catch(e){}
        return '';
      }
      function nameOf(v, url){
        var t = String(v.getAttribute('title') || v.getAttribute('aria-label') || '').trim();
        if(t) return t.slice(0, 80);
        try{ return decodeURIComponent(new URL(url).pathname.split('/').pop() || '') || '网页视频'; }
        catch(e){ return '网页视频'; }
      }
      function srcOf(v){
        var raw = v.currentSrc || v.getAttribute('src') || '';
        if(!raw){
          var s = v.querySelector('source[src]');
          if(s) raw = s.getAttribute('src') || '';
        }
        return abs(raw);
      }
      var badges = [];
      function layoutBadges(){
        for(var i=0;i<badges.length;i++){
          var pair = badges[i], v = pair[0], b = pair[1];
          if(!v.parentNode){ b.style.display='none'; continue; }
          var r = v.getBoundingClientRect();
          if(r.width < 60 || r.height < 40 || r.bottom < 0 || r.top > window.innerHeight){
            b.style.display='none';
          } else {
            b.style.display='block';
            b.style.top = Math.max(4, r.top + 8) + 'px';
            b.style.left = Math.max(4, Math.min(window.innerWidth - 86, r.right - 86)) + 'px';
          }
        }
      }
      function addBadge(v){
        if(v.getAttribute('data-pager-video-badge') === '1') return;
        v.setAttribute('data-pager-video-badge','1');
        var b = document.createElement('button');
        b.type = 'button';
        b.textContent = '独立播放';
        b.setAttribute('data-pager-video-btn','1');
        b.style.cssText = 'position:fixed;top:0;left:0;z-index:2147483640;display:none;' +
          'background:rgba(11,107,203,.92);color:#fff;border:0;border-radius:6px;' +
          'padding:5px 9px;font:12px/1.2 -apple-system,sans-serif;cursor:pointer;';
        b.addEventListener('click', function(ev){
          ev.preventDefault(); ev.stopPropagation();
          var url = srcOf(v);
          if(url) post({action:'openVideo', url:url, name:nameOf(v, url)});
        });
        (document.body || document.documentElement).appendChild(b);
        badges.push([v, b]);
      }
      function scan(){
        try{
          var vs = document.querySelectorAll('video');
          var items = [];
          for(var i=0;i<vs.length;i++){
            var v = vs[i];
            var url = srcOf(v);
            if(!url) continue;
            addBadge(v);
            items.push({url:url, name:nameOf(v, url)});
          }
          layoutBadges();
          if(items.length) post({action:'videos', items:items});
        }catch(e){}
      }
      window.addEventListener('scroll', layoutBadges, true);
      window.addEventListener('resize', layoutBadges);
      window.__pagerVideoScan = scan;
      setTimeout(scan, 600);
      window.addEventListener('load', function(){ setTimeout(scan, 500); });
      try{
        var mo = new MutationObserver(function(){
          if(window.__pagerVideoScanTimer) return;
          window.__pagerVideoScanTimer = setTimeout(function(){
            window.__pagerVideoScanTimer = null; scan();
          }, 800);
        });
        var root = document.body || document.documentElement;
        if(root) mo.observe(root, {childList:true, subtree:true});
      }catch(e){}
    })();
    """#

    /// 点选屏蔽注入的 CSS
    static func elementBlockCSS(_ rules: [String]) -> String {
        guard !rules.isEmpty else { return "" }
        let escaped = rules.map {
            $0.replacingOccurrences(of: "\\", with: "\\\\")
              .replacingOccurrences(of: "'", with: "\\'")
              .replacingOccurrences(of: "\n", with: "\\n")
              .replacingOccurrences(of: "\r", with: "\\r")
              .replacingOccurrences(of: "\u{2028}", with: "\\u2028")
              .replacingOccurrences(of: "\u{2029}", with: "\\u2029")
        }
        let joined = escaped.joined(separator: ",")
        return #"""
        (function(){
          if(!document.head) return;
          var css = '@@RULES@@{display:none !important;}';
          var s = document.getElementById('pager-block-css');
          if(!s){ s = document.createElement('style'); s.id='pager-block-css'; document.head.appendChild(s); }
          s.textContent = css;
        })();
        """#.replacingOccurrences(of: "@@RULES@@", with: joined)
    }

    /// 点选广告/元素模式
    static let pickerJS = #"""
    (function(){
      if(window.__pagerPicker){ window.__pagerPicker.off(); return; }
      var hl = null, sx = 0, sy = 0, dragged = false;
      function esc(s){
        s = String(s);
        var out = '';
        for(var i=0;i<s.length;i++){
          var ch = s.charAt(i), code = s.charCodeAt(i);
          if(i === 0 && code >= 48 && code <= 57){ out += '\\' + code.toString(16) + ' '; }
          else if(/[a-zA-Z0-9_-]/.test(ch)){ out += ch; }
          else { out += '\\' + ch; }
        }
        return out;
      }
      function selectorOf(el){
        if(!el || el === document.body || el === document.documentElement) return '';
        if(el.id) return '#' + esc(el.id);
        var parts = [];
        var cur = el;
        while(cur && cur !== document.body && cur !== document.documentElement && parts.length < 5){
          var tag = cur.tagName.toLowerCase();
          var idx = 1, sib = cur.previousElementSibling;
          while(sib){ if(sib.tagName === cur.tagName) idx++; sib = sib.previousElementSibling; }
          var part = tag;
          if(cur.className && typeof cur.className === 'string'){
            var c = cur.className.trim().split(/\s+/).filter(Boolean).slice(0,2).map(esc).join('.');
            if(c) part += '.' + c;
          }
          if(idx > 1 || part.indexOf('.') < 0) part += ':nth-of-type(' + idx + ')';
          parts.unshift(part);
          cur = cur.parentElement;
        }
        return parts.join(' > ');
      }
      function onStart(e){
        if(e.touches && e.touches[0]){ sx = e.touches[0].clientX; sy = e.touches[0].clientY; dragged = false; }
      }
      function onMove(e){
        if(e.touches && e.touches[0]){
          var dx = e.touches[0].clientX - sx, dy = e.touches[0].clientY - sy;
          if(dx*dx + dy*dy > 144) dragged = true;
        }
        var t = e.target;
        if(!t || t.id === 'pager-picker-bar') return;
        if(hl) hl.style.outline = '';
        hl = t;
        hl.style.outline = '3px solid #ff4d4f';
        hl.style.outlineOffset = '-2px';
      }
      function onPick(e){
        if(dragged){ dragged = false; return; }
        var t = e.target;
        if(!t || t.id === 'pager-picker-bar') return;
        e.preventDefault(); e.stopPropagation();
        var sel = selectorOf(t);
        if(sel && window.webkit && window.webkit.messageHandlers && window.webkit.messageHandlers.pagerPicker){
          window.webkit.messageHandlers.pagerPicker.postMessage({
            selector: sel,
            text: String(t.innerText || t.tagName).slice(0,80),
            host: location.host
          });
        }
        off();
      }
      function off(){
        document.removeEventListener('touchstart', onStart, true);
        document.removeEventListener('touchmove', onMove, true);
        document.removeEventListener('mousemove', onMove, true);
        document.removeEventListener('touchend', onPick, true);
        document.removeEventListener('click', onPick, true);
        if(hl) hl.style.outline = '';
        hl = null;
        var bar = document.getElementById('pager-picker-bar');
        if(bar) bar.remove();
        window.__pagerPicker = null;
      }
      var bar = document.createElement('div');
      bar.id = 'pager-picker-bar';
      bar.textContent = '点选要屏蔽的元素 · 点击顶部提示条取消';
      bar.style.cssText = 'position:fixed;top:0;left:0;right:0;z-index:2147483647;background:#1358AC;color:#fff;font:14px/1.4 -apple-system,sans-serif;text-align:center;padding:10px 12px;';
      bar.addEventListener('click', off);
      document.documentElement.appendChild(bar);
      document.addEventListener('touchstart', onStart, true);
      document.addEventListener('touchmove', onMove, true);
      document.addEventListener('mousemove', onMove, true);
      document.addEventListener('touchend', onPick, true);
      document.addEventListener('click', onPick, true);
      window.__pagerPicker = { off: off };
    })();
    """#

    /// GM API 兼容层 + 全局错误日志
    static func bridgeJS(gmValues: [String: String]) -> String {
        let json = (try? JSONSerialization.data(withJSONObject: gmValues)) ?? Data("{}".utf8)
        let jsonStr = String(data: json, encoding: .utf8) ?? "{}"
        // 嵌入到 JS 单引号字符串：反斜杠、单引号、换行都必须转义，否则 JSON.parse 会失败
        let escaped = jsonStr
            .replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "'", with: "\\'")
            .replacingOccurrences(of: "\n", with: "\\n")
            .replacingOccurrences(of: "\r", with: "\\r")
            .replacingOccurrences(of: "\u{2028}", with: "\\u2028")
            .replacingOccurrences(of: "\u{2029}", with: "\\u2029")
        return #"""
        (function(){
          window.__pagerReady = true;
          function post(obj){
            if(window.webkit && window.webkit.messageHandlers && window.webkit.messageHandlers.pagerBridge){
              try{ window.webkit.messageHandlers.pagerBridge.postMessage(obj); }catch(e){}
            }
          }
          window.__gmValues = JSON.parse('@@GM@@');
          window.__gmCallbacks = {};
          window.GM_getValue = function(k, def){
            return Object.prototype.hasOwnProperty.call(window.__gmValues, k) ? window.__gmValues[k] : def;
          };
          window.GM_setValue = function(k, v){
            window.__gmValues[k] = String(v);
            post({action:'gmSet', key:k, value:String(v)});
          };
          window.GM_deleteValue = function(k){
            delete window.__gmValues[k];
            post({action:'gmDelete', key:k});
          };
          window.GM_xmlhttpRequest = function(detail){
            detail = detail || {};
            var id = 'gm_' + Date.now() + '_' + Math.floor(Math.random()*100000);
            window.__gmCallbacks[id] = {
              onload: typeof detail.onload === 'function' ? detail.onload : null,
              onerror: typeof detail.onerror === 'function' ? detail.onerror : null,
              ontimeout: typeof detail.ontimeout === 'function' ? detail.ontimeout : null
            };
            post({action:'gmXHR', id:id, method:detail.method||'GET', url:detail.url,
                  headers:detail.headers||{}, data:detail.data||null,
                  timeout: (typeof detail.timeout === 'number' ? detail.timeout : 0)});
            return {abort:function(){
              if(window.__gmCallbacks){ delete window.__gmCallbacks[id]; }
              post({action:'gmAbort', id:id});
            }};
          };
          var __lastErrAt = 0;
          function reportError(msg){
            var now = Date.now();
            if(now - __lastErrAt < 1000) return;   // 页面报错可能刷屏，最多每秒记一条
            __lastErrAt = now;
            post({action:'log', source:'Page', message:String(msg).slice(0, 500)});
          }
          window.addEventListener('error', function(e){
            reportError(String(e.message||'') + ' @ ' + String(e.filename||'').slice(-60) + ':' + String(e.lineno||''));
          });
          window.addEventListener('unhandledrejection', function(e){
            reportError(String(e.reason||'unhandled rejection'));
          });
        })();
        """#.replacingOccurrences(of: "@@GM@@", with: escaped)
    }

    /// 扫描当前页面 localStorage / sessionStorage / document.cookie 中的 token
    static let tokenScanJS = #"""
    (function(){
      var out = [];
      var rx = /(token|auth|jwt|session|access|refresh|bearer|secret|key)/i;
      function add(src, k, v){
        if(rx.test(k) && typeof v === 'string' && v.length > 0 && v.length < 1200){
          out.push({source:src, key:k, value:v});
        }
      }
      try{
        for(var i=0;i<localStorage.length;i++){ var k=localStorage.key(i); add('localStorage',k,localStorage.getItem(k)); }
        for(var j=0;j<sessionStorage.length;j++){ var k2=sessionStorage.key(j); add('sessionStorage',k2,sessionStorage.getItem(k2)); }
        document.cookie.split(';').forEach(function(c){
          var p = c.indexOf('='); if(p>0) add('cookie', c.slice(0,p).trim(), c.slice(p+1).trim());
        });
      }catch(e){}
      if(window.webkit && window.webkit.messageHandlers && window.webkit.messageHandlers.pagerBridge){
        window.webkit.messageHandlers.pagerBridge.postMessage({action:'tokens', items:out});
      }
    })();
    """#

    /// 嗅探 <a download> 与 blob 下载链接
    static let downloadHookJS = #"""
    (function(){
      if(window.__pagerDownloadHook) return;
      window.__pagerDownloadHook = true;
      document.addEventListener('click', function(e){
        try{
          var a = e.target;
          while(a && a.tagName !== 'A') a = a.parentElement;
          if(!a) return;
          var rawHref = a.getAttribute('href') || '';
          var absHref = a.href || '';
          var dl = a.hasAttribute('download');
          if(!dl && rawHref.indexOf('blob:') !== 0 && rawHref.indexOf('data:') !== 0) return;
          var name = a.getAttribute('download') || (a.innerText || '').trim().slice(0,60) || 'download';
          function postBridge(obj){
            if(window.webkit && window.webkit.messageHandlers && window.webkit.messageHandlers.pagerBridge){
              window.webkit.messageHandlers.pagerBridge.postMessage(obj);
            }
          }
          if(rawHref.indexOf('blob:') === 0){
            e.preventDefault();
            fetch(rawHref).then(function(r){ return r.blob(); }).then(function(b){
              if(b.size > 20 * 1024 * 1024){
                postBridge({action:'log', source:'Download', message:'Blob 超过 20MB，已跳过：' + name});
                return;
              }
              var fr = new FileReader();
              fr.onload = function(){
                postBridge({
                  action:'blobDownload', name:name, mime:b.type, base64:String(fr.result||'').split(',')[1] || ''
                });
              };
              fr.readAsDataURL(b);
            }).catch(function(){
              postBridge({action:'log', source:'Download', message:'Blob 读取失败：' + name});
            });
          } else if (rawHref.indexOf('data:') === 0) {
            e.preventDefault();
            var m = rawHref.match(/^data:([^,]*?)(;base64)?,(.*)$/i);
            if(!m) return;
            var b64 = '';
            if(m[2]){
              b64 = m[3] || '';
            } else {
              try{
                var text = decodeURIComponent(m[3] || '');
                b64 = btoa(unescape(encodeURIComponent(text)));
              }catch(err){ b64 = ''; }
            }
            if(b64){
              postBridge({ action:'blobDownload', name:name, mime:(m[1] || 'application/octet-stream').split(';')[0], base64:b64 });
            }
          } else if (dl && /^https?:/i.test(absHref)) {
            // 仅拦截真实 http(s) 链接；href 为空/#/javascript: 的 <a download> 交给页面自己的脚本处理
            e.preventDefault();
            postBridge({action:'linkDownload', name:name, url:absHref});
          }
        }catch(err){}
      }, true);
    })();
    """#

    /// 文件嗅探：扫描页面里指向常见文件的链接与媒体资源，去重后上报原生
    static let sniffJS = #"""
    (function(){
      if(window.__pagerSniffInstalled){
        if(typeof window.__pagerSniffReport === 'function'){
          try{ window.__pagerSniffReport(); }catch(e){}
        }
        return;
      }
      window.__pagerSniffInstalled = true;
      var EXTS = ['pdf','zip','rar','7z','tar','gz','bz2','xz','tgz','iso',
        'doc','docx','xls','xlsx','ppt','pptx','txt','csv','rtf','epub','mobi','azw3','md','wps','ofd',
        'mp4','mov','m4v','mkv','avi','webm','flv','wmv','ts',
        'mp3','m4a','flac','wav','aac','ogg','m3u8',
        'jpg','jpeg','png','gif','webp','bmp','heic','heif','tif','tiff','svg',
        'apk','ipa','exe','dmg','msi','pkg','deb','rpm','bin'];
      function post(obj){
        try{
          if(window.webkit && window.webkit.messageHandlers && window.webkit.messageHandlers.pagerBridge){
            window.webkit.messageHandlers.pagerBridge.postMessage(obj);
          }
        }catch(e){}
      }
      function extOf(url){
        try{
          var u = new URL(url, location.href);
          if(u.protocol !== 'http:' && u.protocol !== 'https:') return '';
          var m = u.pathname.match(/\.([a-zA-Z0-9]{1,5})$/);
          if(!m) return '';
          var e = m[1].toLowerCase();
          return EXTS.indexOf(e) >= 0 ? e : '';
        }catch(err){ return ''; }
      }
      function fileName(url, text){
        try{
          var u = new URL(url, location.href);
          var last = u.pathname.split('/').pop() || '';
          last = decodeURIComponent(last);
          if(last) return last;
        }catch(e){}
        var t = String(text || '').replace(/\s+/g, ' ').trim();
        return t ? t.slice(0, 80) : 'file';
      }
      var lastAt = 0, pending = null, timer = null;
      function report(){
        var now = Date.now();
        if(now - lastAt < 1500){
          if(!pending){
            pending = setTimeout(function(){ pending = null; report(); }, 1600);
          }
          return;
        }
        lastAt = now;
        var out = [], seen = {};
        function add(raw, text){
          if(!raw) return;
          var abs;
          try{ abs = new URL(raw, location.href).href; }catch(e){ return; }
          if(abs.length > 2000) return;
          if(abs === location.href || seen[abs]) return;
          var e = extOf(abs);
          if(!e) return;
          seen[abs] = 1;
          out.push({url: abs, name: fileName(abs, text), ext: e});
        }
        try{
          var links = document.querySelectorAll('a[href]');
          for(var i=0;i<links.length && out.length<100;i++){
            var a = links[i];
            var href = a.getAttribute('href') || '';
            if(!href || href.charAt(0) === '#' || /^(javascript|mailto|tel):/i.test(href)) continue;
            add(a.href, a.innerText || a.getAttribute('title') || '');
          }
          var media = document.querySelectorAll('video[src],audio[src],source[src],object[data],embed[src]');
          for(var j=0;j<media.length && out.length<120;j++){
            var m = media[j];
            var src = m.getAttribute('src') || m.getAttribute('data') || '';
            if(src) add(src, '');
          }
        }catch(err){}
        if(out.length) post({action:'sniffed', items: out});
      }
      function schedule(){
        if(timer) return;
        timer = setTimeout(function(){ timer = null; report(); }, 1500);
      }
      window.__pagerSniffReport = report;
      setTimeout(report, 500);
      window.addEventListener('load', function(){ setTimeout(report, 500); });
      try{
        var mo = new MutationObserver(schedule);
        var root = document.body || document.documentElement;
        if(root) mo.observe(root, {childList:true, subtree:true});
      }catch(err){}
    })();
    """#

    /// 读取 Bing 分页链接；手机版页面没有静态分页，按 first 参数推导（请求需带 X-Requested-With），并在结果底部注入上一页/下一页
    static let bingPaginationJS = #"""
    (function(){
      function pick(sels){
        for(var i=0;i<sels.length;i++){
          var a = document.querySelector(sels[i]);
          if(a && a.href && /^https?:/i.test(a.href)) return a.href;
        }
        return '';
      }
      function post(msg){
        try{
          if(window.webkit && window.webkit.messageHandlers && window.webkit.messageHandlers.pagerBridge){
            window.webkit.messageHandlers.pagerBridge.postMessage(msg);
          }
        }catch(e){}
      }
      function pickText(re){
        var cands = document.querySelectorAll('a[href]');
        for(var i=0;i<cands.length;i++){
          var e = cands[i];
          try{
            if(e.closest && e.closest('#b_results li.b_algo, #b_ans, #b_context')) continue;
          }catch(err){}
          var t = (e.textContent || '').replace(/\s+/g, '').trim();
          if(t.length <= 14 && re.test(t) && /^https?:/i.test(e.href)) return e.href;
        }
        return '';
      }
      var next = pick(['a.sb_pagN','a[title="下一页"]','a[aria-label="下一页"]','a[aria-label="Next page"]','.b_widePag[title*="下一页"]']) ||
                 pickText(/^(下一页|下页)(›|>|»)*$/i);
      var prev = pick(['a.sb_pagP','a[title="上一页"]','a[aria-label="上一页"]','a[aria-label="Previous page"]']) ||
                 pickText(/^(上一页|上页)(‹|<|«)*$/i);

      // 手机版：按 first 参数推导上一页/下一页
      function mobilePages(){
        try{
          var host = String(location.hostname || '').toLowerCase();
          if(!(host === 'bing.com' || /\.bing\.com$/.test(host))) return null;
          if(!/^\/search\/?$/i.test(location.pathname)) return null;
          if(!/Mobi|iPhone|iPod|Android/i.test(navigator.userAgent || '')) return null;
          if(!document.querySelector('#b_results') && !document.querySelector('#b_content')) return null;
          var cur = new URL(location.href);
          var first = parseInt(cur.searchParams.get('first') || '1', 10);
          if(isNaN(first) || first < 1) first = 1;
          // 实测：手机版只有带 ds=mobileweb 且请求带 X-Requested-With 才真正换页
          function pageURL(f){
            var v = new URL(cur.href);
            if(f <= 1) v.searchParams.delete('first');
            else v.searchParams.set('first', String(f));
            v.searchParams.set('ds', 'mobileweb');
            return v.href;
          }
          return {first:first, prev:(first > 1 ? pageURL(first - 10) : ''), next:pageURL(first + 10)};
        }catch(e){ return null; }
      }

      // 在结果列表底部插入「上一页 / 第 N 页 / 下一页」
      function injectInline(m){
        var id = 'pager-inline-pager';
        var old = document.getElementById(id);
        if(old && old.parentNode) old.parentNode.removeChild(old);
        var wrap = document.createElement('div');
        wrap.id = id;
        wrap.setAttribute('style', 'display:flex;align-items:center;justify-content:space-between;gap:8px;margin:14px 12px 22px;padding:10px 12px;border:1px solid rgba(0,0,0,.08);border-radius:12px;background:#f4f6fa;box-sizing:border-box;font-size:16px;');
        function makeBtn(text, url, enabled){
          var b = document.createElement('a');
          b.textContent = text;
          if(enabled){
            b.setAttribute('href', url);
            b.setAttribute('style', 'display:inline-block;padding:8px 14px;border-radius:9px;text-decoration:none;font-weight:600;color:#0a57c2;background:#ffffff;box-shadow:0 1px 2px rgba(0,0,0,.12);');
            b.addEventListener('click', function(ev){
              ev.preventDefault();
              if(b.getAttribute('data-busy') === '1') return;
              b.setAttribute('data-busy', '1');
              b.style.opacity = '0.45';
              post({action:'paginationNav', url:url, xhr:true});
            });
          } else {
            b.setAttribute('href', 'javascript:void(0)');
            b.setAttribute('style', 'display:inline-block;padding:8px 14px;border-radius:9px;text-decoration:none;font-weight:600;color:#b6bbc4;pointer-events:none;');
          }
          return b;
        }
        var left = makeBtn('‹ 上一页', m.prev, !!m.prev);
        var mid = document.createElement('span');
        mid.textContent = '第 ' + Math.max(1, Math.floor((m.first - 1) / 10) + 1) + ' 页';
        mid.setAttribute('style', 'flex:1;text-align:center;color:#6b7280;font-size:14px;');
        var right = makeBtn('下一页 ›', m.next, true);
        wrap.appendChild(left);
        wrap.appendChild(mid);
        wrap.appendChild(right);
        var results = document.getElementById('b_results');
        if(results && results.parentNode){
          results.parentNode.insertBefore(wrap, results.nextSibling);
        } else {
          var content = document.getElementById('b_content') || document.body || document.documentElement;
          content.appendChild(wrap);
        }
      }

      function report(){
        if(next || prev){
          post({action:'pagination', next:next, prev:prev, xhr:false});
          return true;
        }
        var m = mobilePages();
        if(!m) return false;
        // 底部已有常显的 App 翻页栏，这里只上报链接，不再往页面里插入第二套「上一页/下一页」
        post({action:'pagination', next:m.next, prev:m.prev, xhr:true});
        return true;
      }

      if(!report()){
        // 页面结果可能异步渲染，稍后重试；最多约 8 秒
        var tries = 0;
        var timer = setInterval(function(){
          tries++;
          if(report() || tries >= 20) clearInterval(timer);
        }, 400);
      }
    })();
    """#

    /// 按 @run-at 包装用户脚本
    static func wrapUserScript(_ script: UserScript) -> (source: String, injectionTime: WKUserScriptInjectionTime) {
        // 前后各留换行：避免脚本最后一行是 // 注释时把后面的 }catch 吃掉
        let body = "\n" + script.source + "\n"
        let time: WKUserScriptInjectionTime = script.runAt == "document-start" ? .atDocumentStart : .atDocumentEnd
        let safeName = script.name
            .replacingOccurrences(of: "\\", with: "")
            .replacingOccurrences(of: "'", with: "")
            .replacingOccurrences(of: "\n", with: " ")
            .replacingOccurrences(of: "\r", with: " ")
            .replacingOccurrences(of: "\u{2028}", with: " ")
            .replacingOccurrences(of: "\u{2029}", with: " ")
        let wrapped: String
        if script.runAt == "document-idle" {
            wrapped = #"""
            (function(){
              function run(){ try{ @@BODY@@ }catch(e){
                if(window.webkit && window.webkit.messageHandlers && window.webkit.messageHandlers.pagerBridge){
                  window.webkit.messageHandlers.pagerBridge.postMessage({action:'log',source:'@@NAME@@',message:String(e)});
                }
              }}
              if(document.readyState === 'complete') setTimeout(run, 60);
              else window.addEventListener('load', function(){ setTimeout(run, 60); }, {once:true});
            })();
            """#.replacingOccurrences(of: "@@NAME@@", with: safeName)
                .replacingOccurrences(of: "@@BODY@@", with: body)
        } else {
            wrapped = #"""
            (function(){ try{ @@BODY@@ }catch(e){
              if(window.webkit && window.webkit.messageHandlers && window.webkit.messageHandlers.pagerBridge){
                window.webkit.messageHandlers.pagerBridge.postMessage({action:'log',source:'@@NAME@@',message:String(e)});
              }
            }})();
            """#.replacingOccurrences(of: "@@NAME@@", with: safeName)
                .replacingOccurrences(of: "@@BODY@@", with: body)
        }
        return (wrapped, time)
    }
}
