using System;
using System.Collections.Generic;
using System.Linq;
using System.Text;
using System.Threading.Tasks;
using NativeUI;
using CitizenFX.Core;
using System.Windows.Forms;

namespace CharacterCreator
{
    public class Menu : BaseScript
    {
        MenuPool menuPool;
        public UIMenu characterMenu;
        

        public Menu()
        {

            //EventHandlers["OpenCharacterCreator"] += new Action(ShowHide);
            menuPool = new MenuPool();
            characterMenu = new UIMenu("TITLE", "~b~SUBTITLE");
            characterMenu.AddItem(new UIMenuItem("Simple Button"));
            characterMenu.AddItem(new UIMenuCheckboxItem("Simple Checkbox", false));
            characterMenu.AddItem(new UIMenuListItem("Simple List", new List<dynamic> { "Item 1", "Item 2", "Item 3" }, 0));
            characterMenu.AddItem(new UIMenuItem("Another Button", "Items can have descriptions too!"));
            characterMenu.RefreshIndex();
            menuPool.Add(characterMenu);
            menuPool.RefreshIndex();
            Tick += OnTick;
            

        }

       

        public void ShowHide() {
            characterMenu.Visible = !characterMenu.Visible;
        }

        public async Task OnTick()
        {
            
            menuPool.ProcessMenus();
            await Task.FromResult(0);

        }


    }
}
