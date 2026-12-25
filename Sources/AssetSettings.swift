import AppKit

/// Settings are deliberately a normal, user-activated window. The HUD remains
/// a nonactivating floating panel and does not steal keyboard focus.
final class AssetSettings: NSObject, NSTableViewDataSource, NSTableViewDelegate, NSSearchFieldDelegate {
    let window:NSWindow
    private let selection:AssetSelection
    private let catalog:AssetCatalog
    private let changed:()->Void
    private let selectedTable=NSTableView()
    private let availableTable=NSTableView()
    private let search=NSSearchField()
    private let notice=NSTextField(labelWithString:"")
    private let addButton=NSButton(title:"添加",target:nil,action:nil)
    private let removeButton=NSButton(title:"移除",target:nil,action:nil)
    private let upButton=NSButton(title:"上移 ↑",target:nil,action:nil)
    private let downButton=NSButton(title:"下移 ↓",target:nil,action:nil)
    private var candidates:[AssetSpec]=[]
    private var all:[AssetSpec]=[]

    init(selection:AssetSelection,catalog:AssetCatalog,changed:@escaping()->Void){
        self.selection=selection;self.catalog=catalog;self.changed=changed
        window=NSWindow(contentRect:NSRect(x:0,y:0,width:620,height:390),styleMask:[.titled,.closable,.miniaturizable],backing:.buffered,defer:false)
        super.init()
        window.title="管理监控币种";window.isReleasedWhenClosed=false
        window.center()
        let root=NSStackView();root.orientation = .vertical;root.alignment = .leading;root.spacing=12
        root.translatesAutoresizingMaskIntoConstraints=false
        let container=NSView();container.addSubview(root)
        NSLayoutConstraint.activate([root.leadingAnchor.constraint(equalTo:container.leadingAnchor,constant:16),
          root.trailingAnchor.constraint(equalTo:container.trailingAnchor,constant:-16),root.topAnchor.constraint(equalTo:container.topAnchor,constant:16),
          root.bottomAnchor.constraint(lessThanOrEqualTo:container.bottomAnchor,constant:-16)])
        window.contentView=container
        let headline=NSTextField(labelWithString:"添加、移除并排列币种")
        headline.font = .systemFont(ofSize:17,weight:.semibold);root.addArrangedSubview(headline)
        let sub=NSTextField(labelWithString:"悬浮窗按所选顺序显示；币安 U 本位 USDT 永续合约。最多 \(AssetSelection.limit) 项。")
        sub.textColor = .secondaryLabelColor;root.addArrangedSubview(sub)
        let columns=NSStackView();columns.orientation = .horizontal;columns.alignment = .top;columns.spacing=16
        root.addArrangedSubview(columns)
        let left=NSStackView();left.orientation = .vertical;left.alignment = .leading;left.spacing=8
        let right=NSStackView();right.orientation = .vertical;right.alignment = .leading;right.spacing=8
        columns.addArrangedSubview(left);columns.addArrangedSubview(right)
        left.addArrangedSubview(NSTextField(labelWithString:"已选币种（按顺序）"))
        right.addArrangedSubview(NSTextField(labelWithString:"搜索支持的币种"))
        search.placeholderString="BTC、SOL、BNB 等";search.delegate=self
        search.widthAnchor.constraint(equalToConstant:280).isActive=true;right.addArrangedSubview(search)
        left.addArrangedSubview(tableScroll(selectedTable,width:275,height:220))
        right.addArrangedSubview(tableScroll(availableTable,width:280,height:188))
        let actions=NSStackView(views:[upButton,downButton,removeButton]);actions.spacing=6
        left.addArrangedSubview(actions);right.addArrangedSubview(addButton)
        for (button,action) in [(addButton,#selector(add)),(removeButton,#selector(remove)),(upButton,#selector(up)),(downButton,#selector(down))]{
            button.target=self;button.action=action;button.bezelStyle = .rounded
        }
        availableTable.target=self;availableTable.doubleAction=#selector(add)
        notice.textColor = .secondaryLabelColor;notice.font = .systemFont(ofSize:11)
        root.addArrangedSubview(notice)
        reload()
    }

    private func tableScroll(_ table:NSTableView,width:CGFloat,height:CGFloat)->NSScrollView{
        let c=NSTableColumn(identifier:NSUserInterfaceItemIdentifier("asset"));c.width=width-20
        table.addTableColumn(c);table.headerView=nil;table.rowHeight=27;table.usesAlternatingRowBackgroundColors=true
        table.dataSource=self;table.delegate=self;table.allowsMultipleSelection=false
        let sc=NSScrollView();sc.documentView=table;sc.hasVerticalScroller=true;sc.autohidesScrollers=true;sc.borderType = .bezelBorder
        sc.widthAnchor.constraint(equalToConstant:width).isActive=true;sc.heightAnchor.constraint(equalToConstant:height).isActive=true
        return sc
    }
    func open(){
        all=catalog.assets;reload();notice.stringValue="正在获取币安 U 本位永续合约目录…"
        window.makeKeyAndOrderFront(nil);NSApp.activate(ignoringOtherApps:true)
        catalog.load{[weak self] list,full in
            guard let self=self else{return};self.all=list
            if self.selection.enrich(with:list,marketVerified:self.catalog.marketVerified){self.changed()}
            self.reload()
            self.notice.stringValue=full ? "已加载 \(list.count) 个活跃 USDT 永续合约 · 图标来自币安官方 CDN":"部分目录暂不可用 · 已保留现有选择，可关闭后重试"
        }
    }
    func reload(){
        let term=search.stringValue.trimmingCharacters(in:.whitespacesAndNewlines)
        let already=Set(selection.assets.map(\.symbol))
        let available=all.filter{!already.contains($0.symbol) && (term.isEmpty || $0.symbol.localizedCaseInsensitiveContains(term) || $0.name.localizedCaseInsensitiveContains(term))}
        candidates=available.sorted{ a,b in
            let aMatch=a.symbol.caseInsensitiveCompare(term) == .orderedSame
            let bMatch=b.symbol.caseInsensitiveCompare(term) == .orderedSame
            return aMatch != bMatch ? aMatch : a.symbol<b.symbol
        }
        selectedTable.reloadData();availableTable.reloadData();updateButtons()
    }
    func numberOfRows(in tableView:NSTableView)->Int{tableView===selectedTable ? selection.assets.count:candidates.count}
    func tableView(_ tableView:NSTableView,viewFor tableColumn:NSTableColumn?,row:Int)->NSView?{
        let list=tableView===selectedTable ? selection.assets:candidates
        guard list.indices.contains(row) else{return nil}
        let a=list[row]
        let text=NSTextField(labelWithString:"\(a.symbol)  ·  \(a.name)" + (a.futuresPair == nil ? "  ·  不可用":""))
        text.lineBreakMode = .byTruncatingTail;text.toolTip=a.futuresPair.map{"\($0) · \(a.provider)"} ?? "暂无活跃的 USDT 永续合约"
        return text
    }
    func tableViewSelectionDidChange(_ notification:Notification){updateButtons()}
    func controlTextDidChange(_ obj:Notification){reload()}
    private func updateButtons(){
        let i=selectedTable.selectedRow
        removeButton.isEnabled=selection.assets.indices.contains(i)
        upButton.isEnabled=i>0;downButton.isEnabled=i>=0 && i+1<selection.assets.count
        addButton.isEnabled=candidates.indices.contains(availableTable.selectedRow) && selection.assets.count<AssetSelection.limit
    }
    @objc private func add(){
        let row=availableTable.selectedRow;guard candidates.indices.contains(row) else{return}
        if selection.add(candidates[row]){changed();reload();selectedTable.selectRowIndexes(IndexSet(integer:selection.assets.count-1),byExtendingSelection:false)}
        updateButtons()
    }
    @objc private func remove(){
        let row=selectedTable.selectedRow;guard selection.assets.indices.contains(row) else{return}
        selection.remove(at:row);changed();reload()
    }
    @objc private func up(){move(-1)}
    @objc private func down(){move(1)}
    private func move(_ delta:Int){
        let row=selectedTable.selectedRow
        if selection.move(from:row,by:delta){changed();reload();selectedTable.selectRowIndexes(IndexSet(integer:row+delta),byExtendingSelection:false)}
        updateButtons()
    }
}
